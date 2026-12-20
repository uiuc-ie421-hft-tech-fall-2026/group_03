`timescale 1ns / 1ps
// CHANNEL_*_PAGES (4 KiB units, 0 = off): per-channel weight images at
// CHANNEL_BASE+c*CHANNEL_STRIDE, loaded from channels.hex (tools/sim_layer.py --channel-images).
module layer_control_dma_tb #(parameter integer GROUP_HEADS=1, MVM_PORTS=2, SHARED_QUANT=0,
                              CHANNEL_BASE_PAGES=0, CHANNEL_STRIDE_PAGES=0, VECTOR_LANES=1,
                              WEIGHT_PREFETCH=0, WEIGHTED_DIMENSIONS=4);
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_clear=0,ack=0,busy,done,faulted;
    logic [5:0] cmd_layer=0,errors;
    logic [12:0] cmd_position=0;
    logic [39:0] cmd_x_addr,cmd_y_addr,cmd_workspace_addr;
    logic [6:0] vector_errors,copy_errors;
    logic [8:0] matvec_errors;
    logic [3:0] multihead_errors;
    logic [2:0] cache_errors;
    logic [5:0] attention_errors;
    logic [4:0] active_stage,completed_stages;
    logic stage_done;
    logic [31:0] cycles;
    logic vec_cmd_valid,vec_cmd_ready,vec_ack,vec_done;
    logic [2:0] vec_op;
    logic [15:0] vec_length,vec_position;
    logic [31:0] vec_epsilon;
    logic [39:0] vec_a_addr,vec_b_addr,vec_y_addr;
    logic [6:0] vec_result_errors;
    logic mv_cmd_valid,mv_cmd_ready,mv_ack,mv_done;
    logic [39:0] mv_activation_addr,mv_weight_addr,mv_result_addr,mv_scale_addr;
    logic [15:0] mv_cols,mv_rows,mv_weight_scale;
    logic mv_int16,mv_bf16_input,mv_bf16_output,mv_scale_from_ddr;
    logic signed [8:0] mv_shift;
    logic [8:0] mv_result_errors;
    logic attn_cmd_valid,attn_cmd_ready,attn_ack,attn_done;
    logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr;
    logic [12:0] attn_tokens,attn_position;
    logic [5:0] attn_result_errors;
    logic [15:0] s_axi_awaddr=0;
    logic [2:0] s_axi_awprot=0;
    logic  s_axi_awvalid=0;
    logic  s_axi_awready;
    logic [31:0] s_axi_wdata=0;
    logic [3:0] s_axi_wstrb=0;
    logic  s_axi_wvalid=0;
    logic  s_axi_wready;
    logic [1:0] s_axi_bresp;
    logic  s_axi_bvalid;
    logic  s_axi_bready=0;
    logic [15:0] s_axi_araddr=0;
    logic [2:0] s_axi_arprot=0;
    logic  s_axi_arvalid=0;
    logic  s_axi_arready;
    logic [31:0] s_axi_rdata;
    logic [1:0] s_axi_rresp;
    logic  s_axi_rvalid;
    logic  s_axi_rready=0;
    logic  irq;
    localparam logic [39:0] SCRATCH=40'(bitnet_board_pkg::SCRATCH_BASE),CACHE=40'(bitnet_board_pkg::DDR_BASE+bitnet_model_pkg::KV_OFFSET);
    localparam logic [39:0] X=SCRATCH+40'h40000,Y=SCRATCH+40'h42000,W=SCRATCH;

    logic vec_busy,mv_busy,attn_busy,ddr_busy;
    integer ticks=0,commands=0,token=0,verified_stages=0,verified_elements=0;
    integer reads=0,writes=0,before_reads,before_writes;
    integer fault_stage=-1,fault_kind=0,previous_owner=0;
    wire [1:0] owner=ddr_busy ? 3 : (attn_busy || attn_cmd_valid) ? 2 : (mv_busy || mv_cmd_valid) ? 1 : 0;
    wire [1:0] memory_fault=active_stage==fault_stage ? fault_kind[1:0] : 0;
`ifdef BITNET_CHANNEL_PORTS
    // Per-channel mapping (MVM_PORTS>=8): channel c is memory port 4+c of the one shared image.
    localparam integer CH=MVM_PORTS>=8 ? MVM_PORTS : 1,BUS=MVM_PORTS>=8 ? 4+MVM_PORTS : 4;
`else
    localparam integer BUS=4;
`endif
    logic [BUS-1:0] [39:0] bus_araddr;
    logic [BUS-1:0] [7:0] bus_arlen;
    logic [BUS-1:0] [2:0] bus_arsize;
    logic [BUS-1:0] [1:0] bus_arburst;
    logic [BUS-1:0] [5:0] bus_arid;
    logic [BUS-1:0] [3:0] bus_arcache;
    logic [BUS-1:0] [2:0] bus_arprot;
    logic [BUS-1:0]  bus_arlock;
    logic [BUS-1:0] [3:0] bus_arqos;
    logic [BUS-1:0]  bus_arvalid;
    logic [BUS-1:0]  bus_arready;
    logic [BUS-1:0] [127:0] bus_rdata;
    logic [BUS-1:0] [1:0] bus_rresp;
    logic [BUS-1:0] [5:0] bus_rid;
    logic [BUS-1:0]  bus_rlast;
    logic [BUS-1:0]  bus_rvalid;
    logic [BUS-1:0]  bus_rready;
    logic [BUS-1:0] [39:0] bus_awaddr;
    logic [BUS-1:0] [7:0] bus_awlen;
    logic [BUS-1:0] [2:0] bus_awsize;
    logic [BUS-1:0] [1:0] bus_awburst;
    logic [BUS-1:0] [5:0] bus_awid;
    logic [BUS-1:0] [3:0] bus_awcache;
    logic [BUS-1:0] [2:0] bus_awprot;
    logic [BUS-1:0]  bus_awlock;
    logic [BUS-1:0] [3:0] bus_awqos;
    logic [BUS-1:0]  bus_awvalid;
    logic [BUS-1:0]  bus_awready;
    logic [BUS-1:0] [127:0] bus_wdata;
    logic [BUS-1:0] [15:0] bus_wstrb;
    logic [BUS-1:0]  bus_wlast;
    logic [BUS-1:0]  bus_wvalid;
    logic [BUS-1:0]  bus_wready;
    logic [BUS-1:0] [1:0] bus_bresp;
    logic [BUS-1:0] [5:0] bus_bid;
    logic [BUS-1:0]  bus_bvalid;
    logic [BUS-1:0]  bus_bready;
`ifdef BITNET_CHANNEL_PORTS
    logic [39:0] ch_araddr [CH];
    logic [7:0] ch_arlen [CH];
    logic [2:0] ch_arsize [CH];
    logic [1:0] ch_arburst [CH];
    logic [5:0] ch_arid [CH];
    logic [3:0] ch_arcache [CH];
    logic [2:0] ch_arprot [CH];
    logic ch_arlock [CH];
    logic [3:0] ch_arqos [CH];
    logic ch_arvalid [CH];
    logic ch_rready [CH];
    logic [39:0] ch_awaddr [CH];
    logic [7:0] ch_awlen [CH];
    logic [2:0] ch_awsize [CH];
    logic [1:0] ch_awburst [CH];
    logic [5:0] ch_awid [CH];
    logic [3:0] ch_awcache [CH];
    logic [2:0] ch_awprot [CH];
    logic ch_awlock [CH];
    logic [3:0] ch_awqos [CH];
    logic ch_awvalid [CH];
    logic [127:0] ch_wdata [CH];
    logic [15:0] ch_wstrb [CH];
    logic ch_wlast [CH];
    logic ch_wvalid [CH];
    logic ch_bready [CH];
    logic ch_arready [CH];
    logic ch_rvalid [CH];
    logic ch_awready [CH];
    logic ch_wready [CH];
    logic ch_bvalid [CH];
    logic [127:0] ch_rdata [CH];
    logic [1:0] ch_rresp [CH];
    logic [5:0] ch_rid [CH];
    logic ch_rlast [CH];
    logic [1:0] ch_bresp [CH];
    logic [5:0] ch_bid [CH];
    for(genvar c=0;c<CH;c++) begin : channel
        if(MVM_PORTS>=8) begin : wired
            assign bus_araddr[4+c]=ch_araddr[c];
            assign bus_arlen[4+c]=ch_arlen[c];
            assign bus_arsize[4+c]=ch_arsize[c];
            assign bus_arburst[4+c]=ch_arburst[c];
            assign bus_arid[4+c]=ch_arid[c];
            assign bus_arcache[4+c]=ch_arcache[c];
            assign bus_arprot[4+c]=ch_arprot[c];
            assign bus_arlock[4+c]=ch_arlock[c];
            assign bus_arqos[4+c]=ch_arqos[c];
            assign bus_arvalid[4+c]=ch_arvalid[c];
            assign bus_rready[4+c]=ch_rready[c];
            assign bus_awaddr[4+c]=ch_awaddr[c];
            assign bus_awlen[4+c]=ch_awlen[c];
            assign bus_awsize[4+c]=ch_awsize[c];
            assign bus_awburst[4+c]=ch_awburst[c];
            assign bus_awid[4+c]=ch_awid[c];
            assign bus_awcache[4+c]=ch_awcache[c];
            assign bus_awprot[4+c]=ch_awprot[c];
            assign bus_awlock[4+c]=ch_awlock[c];
            assign bus_awqos[4+c]=ch_awqos[c];
            assign bus_awvalid[4+c]=ch_awvalid[c];
            assign bus_wdata[4+c]=ch_wdata[c];
            assign bus_wstrb[4+c]=ch_wstrb[c];
            assign bus_wlast[4+c]=ch_wlast[c];
            assign bus_wvalid[4+c]=ch_wvalid[c];
            assign bus_bready[4+c]=ch_bready[c];
            assign ch_arready[c]=bus_arready[4+c];
            assign ch_rvalid[c]=bus_rvalid[4+c];
            assign ch_awready[c]=bus_awready[4+c];
            assign ch_wready[c]=bus_wready[4+c];
            assign ch_bvalid[c]=bus_bvalid[4+c];
            assign ch_rdata[c]=bus_rdata[4+c];
            assign ch_rresp[c]=bus_rresp[4+c];
            assign ch_rid[c]=bus_rid[4+c];
            assign ch_rlast[c]=bus_rlast[4+c];
            assign ch_bresp[c]=bus_bresp[4+c];
            assign ch_bid[c]=bus_bid[4+c];
        end else begin : stub
            assign ch_arready[c]=0;
            assign ch_rvalid[c]=0;
            assign ch_awready[c]=0;
            assign ch_wready[c]=0;
            assign ch_bvalid[c]=0;
            assign ch_rdata[c]=0;
            assign ch_rresp[c]=0;
            assign ch_rid[c]=0;
            assign ch_rlast[c]=0;
            assign ch_bresp[c]=0;
            assign ch_bid[c]=0;
        end
    end
`endif
    localparam logic [39:0] CHANNEL_BASE=40'(CHANNEL_BASE_PAGES)<<12,CHANNEL_STRIDE=40'(CHANNEL_STRIDE_PAGES)<<12;
    bitnet_control #(.GROUP_HEADS(GROUP_HEADS),.MVM_PORTS(MVM_PORTS),.SHARED_QUANT(SHARED_QUANT),
                     .CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.VECTOR_LANES(VECTOR_LANES),.WEIGHT_PREFETCH(WEIGHT_PREFETCH),
                     .WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS)) dut (
        .clk(clk),
        .resetn(resetn),
        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awprot(s_axi_awprot),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr),
        .s_axi_arprot(s_axi_arprot),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),
        .irq(irq),
        .m_axi_araddr(bus_araddr[3]),
        .m_axi_arlen(bus_arlen[3]),
        .m_axi_arsize(bus_arsize[3]),
        .m_axi_arburst(bus_arburst[3]),
        .m_axi_arid(bus_arid[3]),
        .m_axi_arcache(bus_arcache[3]),
        .m_axi_arprot(bus_arprot[3]),
        .m_axi_arlock(bus_arlock[3]),
        .m_axi_arqos(bus_arqos[3]),
        .m_axi_arvalid(bus_arvalid[3]),
        .m_axi_arready(bus_arready[3]),
        .m_axi_rdata(bus_rdata[3]),
        .m_axi_rresp(bus_rresp[3]),
        .m_axi_rid(bus_rid[3]),
        .m_axi_rlast(bus_rlast[3]),
        .m_axi_rvalid(bus_rvalid[3]),
        .m_axi_rready(bus_rready[3]),
        .m_axi_awaddr(bus_awaddr[3]),
        .m_axi_awlen(bus_awlen[3]),
        .m_axi_awsize(bus_awsize[3]),
        .m_axi_awburst(bus_awburst[3]),
        .m_axi_awid(bus_awid[3]),
        .m_axi_awcache(bus_awcache[3]),
        .m_axi_awprot(bus_awprot[3]),
        .m_axi_awlock(bus_awlock[3]),
        .m_axi_awqos(bus_awqos[3]),
        .m_axi_awvalid(bus_awvalid[3]),
        .m_axi_awready(bus_awready[3]),
        .m_axi_wdata(bus_wdata[3]),
        .m_axi_wstrb(bus_wstrb[3]),
        .m_axi_wlast(bus_wlast[3]),
        .m_axi_wvalid(bus_wvalid[3]),
        .m_axi_wready(bus_wready[3]),
        .m_axi_bresp(bus_bresp[3]),
        .m_axi_bid(bus_bid[3]),
        .m_axi_bvalid(bus_bvalid[3]),
        .m_axi_bready(bus_bready[3]),
        .mvm_axi_araddr(bus_araddr[1]),
        .mvm_axi_arlen(bus_arlen[1]),
        .mvm_axi_arsize(bus_arsize[1]),
        .mvm_axi_arburst(bus_arburst[1]),
        .mvm_axi_arid(bus_arid[1]),
        .mvm_axi_arcache(bus_arcache[1]),
        .mvm_axi_arprot(bus_arprot[1]),
        .mvm_axi_arlock(bus_arlock[1]),
        .mvm_axi_arqos(bus_arqos[1]),
        .mvm_axi_arvalid(bus_arvalid[1]),
        .mvm_axi_arready(bus_arready[1]),
        .mvm_axi_rdata(bus_rdata[1]),
        .mvm_axi_rresp(bus_rresp[1]),
        .mvm_axi_rid(bus_rid[1]),
        .mvm_axi_rlast(bus_rlast[1]),
        .mvm_axi_rvalid(bus_rvalid[1]),
        .mvm_axi_rready(bus_rready[1]),
        .mvm_axi_awaddr(bus_awaddr[1]),
        .mvm_axi_awlen(bus_awlen[1]),
        .mvm_axi_awsize(bus_awsize[1]),
        .mvm_axi_awburst(bus_awburst[1]),
        .mvm_axi_awid(bus_awid[1]),
        .mvm_axi_awcache(bus_awcache[1]),
        .mvm_axi_awprot(bus_awprot[1]),
        .mvm_axi_awlock(bus_awlock[1]),
        .mvm_axi_awqos(bus_awqos[1]),
        .mvm_axi_awvalid(bus_awvalid[1]),
        .mvm_axi_awready(bus_awready[1]),
        .mvm_axi_wdata(bus_wdata[1]),
        .mvm_axi_wstrb(bus_wstrb[1]),
        .mvm_axi_wlast(bus_wlast[1]),
        .mvm_axi_wvalid(bus_wvalid[1]),
        .mvm_axi_wready(bus_wready[1]),
        .mvm_axi_bresp(bus_bresp[1]),
        .mvm_axi_bid(bus_bid[1]),
        .mvm_axi_bvalid(bus_bvalid[1]),
        .mvm_axi_bready(bus_bready[1]),
        .vec_axi_araddr(bus_araddr[0]),
        .vec_axi_arlen(bus_arlen[0]),
        .vec_axi_arsize(bus_arsize[0]),
        .vec_axi_arburst(bus_arburst[0]),
        .vec_axi_arid(bus_arid[0]),
        .vec_axi_arcache(bus_arcache[0]),
        .vec_axi_arprot(bus_arprot[0]),
        .vec_axi_arlock(bus_arlock[0]),
        .vec_axi_arqos(bus_arqos[0]),
        .vec_axi_arvalid(bus_arvalid[0]),
        .vec_axi_arready(bus_arready[0]),
        .vec_axi_rdata(bus_rdata[0]),
        .vec_axi_rresp(bus_rresp[0]),
        .vec_axi_rid(bus_rid[0]),
        .vec_axi_rlast(bus_rlast[0]),
        .vec_axi_rvalid(bus_rvalid[0]),
        .vec_axi_rready(bus_rready[0]),
        .vec_axi_awaddr(bus_awaddr[0]),
        .vec_axi_awlen(bus_awlen[0]),
        .vec_axi_awsize(bus_awsize[0]),
        .vec_axi_awburst(bus_awburst[0]),
        .vec_axi_awid(bus_awid[0]),
        .vec_axi_awcache(bus_awcache[0]),
        .vec_axi_awprot(bus_awprot[0]),
        .vec_axi_awlock(bus_awlock[0]),
        .vec_axi_awqos(bus_awqos[0]),
        .vec_axi_awvalid(bus_awvalid[0]),
        .vec_axi_awready(bus_awready[0]),
        .vec_axi_wdata(bus_wdata[0]),
        .vec_axi_wstrb(bus_wstrb[0]),
        .vec_axi_wlast(bus_wlast[0]),
        .vec_axi_wvalid(bus_wvalid[0]),
        .vec_axi_wready(bus_wready[0]),
        .vec_axi_bresp(bus_bresp[0]),
        .vec_axi_bid(bus_bid[0]),
        .vec_axi_bvalid(bus_bvalid[0]),
        .vec_axi_bready(bus_bready[0]),
        .attn_axi_araddr(bus_araddr[2]),
        .attn_axi_arlen(bus_arlen[2]),
        .attn_axi_arsize(bus_arsize[2]),
        .attn_axi_arburst(bus_arburst[2]),
        .attn_axi_arid(bus_arid[2]),
        .attn_axi_arcache(bus_arcache[2]),
        .attn_axi_arprot(bus_arprot[2]),
        .attn_axi_arlock(bus_arlock[2]),
        .attn_axi_arqos(bus_arqos[2]),
        .attn_axi_arvalid(bus_arvalid[2]),
        .attn_axi_arready(bus_arready[2]),
        .attn_axi_rdata(bus_rdata[2]),
        .attn_axi_rresp(bus_rresp[2]),
        .attn_axi_rid(bus_rid[2]),
        .attn_axi_rlast(bus_rlast[2]),
        .attn_axi_rvalid(bus_rvalid[2]),
        .attn_axi_rready(bus_rready[2]),
        .attn_axi_awaddr(bus_awaddr[2]),
        .attn_axi_awlen(bus_awlen[2]),
        .attn_axi_awsize(bus_awsize[2]),
        .attn_axi_awburst(bus_awburst[2]),
        .attn_axi_awid(bus_awid[2]),
        .attn_axi_awcache(bus_awcache[2]),
        .attn_axi_awprot(bus_awprot[2]),
        .attn_axi_awlock(bus_awlock[2]),
        .attn_axi_awqos(bus_awqos[2]),
        .attn_axi_awvalid(bus_awvalid[2]),
        .attn_axi_awready(bus_awready[2]),
        .attn_axi_wdata(bus_wdata[2]),
        .attn_axi_wstrb(bus_wstrb[2]),
        .attn_axi_wlast(bus_wlast[2]),
        .attn_axi_wvalid(bus_wvalid[2]),
        .attn_axi_wready(bus_wready[2]),
        .attn_axi_bresp(bus_bresp[2]),
        .attn_axi_bid(bus_bid[2]),
        .attn_axi_bvalid(bus_bvalid[2]),
        .attn_axi_bready(bus_bready[2])
`ifdef BITNET_CHANNEL_PORTS
        ,
        .ch_axi_araddr(ch_araddr),
        .ch_axi_arlen(ch_arlen),
        .ch_axi_arsize(ch_arsize),
        .ch_axi_arburst(ch_arburst),
        .ch_axi_arid(ch_arid),
        .ch_axi_arcache(ch_arcache),
        .ch_axi_arprot(ch_arprot),
        .ch_axi_arlock(ch_arlock),
        .ch_axi_arqos(ch_arqos),
        .ch_axi_arvalid(ch_arvalid),
        .ch_axi_rready(ch_rready),
        .ch_axi_awaddr(ch_awaddr),
        .ch_axi_awlen(ch_awlen),
        .ch_axi_awsize(ch_awsize),
        .ch_axi_awburst(ch_awburst),
        .ch_axi_awid(ch_awid),
        .ch_axi_awcache(ch_awcache),
        .ch_axi_awprot(ch_awprot),
        .ch_axi_awlock(ch_awlock),
        .ch_axi_awqos(ch_awqos),
        .ch_axi_awvalid(ch_awvalid),
        .ch_axi_wdata(ch_wdata),
        .ch_axi_wstrb(ch_wstrb),
        .ch_axi_wlast(ch_wlast),
        .ch_axi_wvalid(ch_wvalid),
        .ch_axi_bready(ch_bready),
        .ch_axi_arready(ch_arready),
        .ch_axi_rvalid(ch_rvalid),
        .ch_axi_awready(ch_awready),
        .ch_axi_wready(ch_wready),
        .ch_axi_bvalid(ch_bvalid),
        .ch_axi_rdata(ch_rdata),
        .ch_axi_rresp(ch_rresp),
        .ch_axi_rid(ch_rid),
        .ch_axi_rlast(ch_rlast),
        .ch_axi_bresp(ch_bresp),
        .ch_axi_bid(ch_bid)
`endif
    );
    assign cmd_ready=dut.lc_cmd_ready;
    assign busy=dut.lc_busy;
    assign done=dut.lc_done;
    assign faulted=dut.lc_faulted;
    assign errors=dut.lc_errors;
    assign vector_errors=dut.lc_vector_errors;
    assign matvec_errors=dut.lc_matvec_errors;
    assign multihead_errors=dut.lc_multihead_errors;
    assign cache_errors=dut.lc_cache_errors;
    assign copy_errors=dut.lc_copy_errors;
    assign attention_errors=dut.lc_attention_errors;
    assign active_stage=dut.lc_active_stage;
    assign completed_stages=dut.lc_completed_stages;
    assign stage_done=dut.lc_stage_done;
    assign cycles=dut.lc_cycles;
    assign vec_cmd_valid=dut.lc_vec_cmd_valid;
    assign vec_op=dut.lc_vec_op;
    assign vec_length=dut.lc_vec_length;
    assign vec_position=dut.lc_vec_position;
    assign vec_epsilon=dut.lc_vec_epsilon;
    assign vec_a_addr=dut.lc_vec_a_addr;
    assign vec_b_addr=dut.lc_vec_b_addr;
    assign vec_y_addr=dut.lc_vec_y_addr;
    assign vec_ack=dut.lc_vec_ack;
    assign mv_cmd_valid=dut.lc_mv_cmd_valid;
    assign mv_activation_addr=dut.lc_mv_activation_addr;
    assign mv_weight_addr=dut.lc_mv_weight_addr;
    assign mv_result_addr=dut.lc_mv_result_addr;
    assign mv_scale_addr=dut.lc_mv_scale_addr;
    assign mv_cols=dut.lc_mv_cols;
    assign mv_rows=dut.lc_mv_rows;
    assign mv_weight_scale=dut.lc_mv_weight_scale;
    assign mv_scale_from_ddr=dut.lc_mv_scale_from_ddr;
    assign mv_shift=dut.lc_mv_shift;
    assign mv_ack=dut.lc_mv_ack;
    assign attn_cmd_valid=dut.lc_attn_cmd_valid;
    assign attn_q_addr=dut.lc_attn_q_addr;
    assign attn_k_addr=dut.lc_attn_k_addr;
    assign attn_v_addr=dut.lc_attn_v_addr;
    assign attn_y_addr=dut.lc_attn_y_addr;
    assign attn_tokens=dut.lc_attn_tokens;
    assign attn_position=dut.lc_attn_position;
    assign attn_ack=dut.lc_attn_ack;
    assign mv_int16=dut.lc_mv_int16;
    assign mv_bf16_input=dut.lc_mv_bf16_input;
    assign mv_bf16_output=dut.lc_mv_bf16_output;
    assign vec_busy=dut.vec_busy;
    assign mv_busy=dut.mvm_busy;
    assign attn_busy=dut.attn_busy;
    assign ddr_busy=dut.ddr_busy;
    assign vec_result_errors=dut.vec_errors;
    assign mv_result_errors=dut.mvm_errors;
    assign attn_result_errors=dut.attn_errors;
    assign vec_done=dut.vec_done;
    assign mv_done=dut.mvm_done;
    assign attn_done=dut.attn_done;
    axi_multiport_test_memory #(.PORTS(BUS),.ADDRESS_BITS(22)) memory (
        .clk(clk),.resetn(resetn),.fault(memory_fault),
        .bus_araddr(bus_araddr),
        .bus_arlen(bus_arlen),
        .bus_arsize(bus_arsize),
        .bus_arburst(bus_arburst),
        .bus_arid(bus_arid),
        .bus_arcache(bus_arcache),
        .bus_arprot(bus_arprot),
        .bus_arlock(bus_arlock),
        .bus_arqos(bus_arqos),
        .bus_arvalid(bus_arvalid),
        .bus_arready(bus_arready),
        .bus_rdata(bus_rdata),
        .bus_rresp(bus_rresp),
        .bus_rid(bus_rid),
        .bus_rlast(bus_rlast),
        .bus_rvalid(bus_rvalid),
        .bus_rready(bus_rready),
        .bus_awaddr(bus_awaddr),
        .bus_awlen(bus_awlen),
        .bus_awsize(bus_awsize),
        .bus_awburst(bus_awburst),
        .bus_awid(bus_awid),
        .bus_awcache(bus_awcache),
        .bus_awprot(bus_awprot),
        .bus_awlock(bus_awlock),
        .bus_awqos(bus_awqos),
        .bus_awvalid(bus_awvalid),
        .bus_awready(bus_awready),
        .bus_wdata(bus_wdata),
        .bus_wstrb(bus_wstrb),
        .bus_wlast(bus_wlast),
        .bus_wvalid(bus_wvalid),
        .bus_wready(bus_wready),
        .bus_bresp(bus_bresp),
        .bus_bid(bus_bid),
        .bus_bvalid(bus_bvalid),
        .bus_bready(bus_bready)
    );

    localparam integer MASK=(1<<22)-1,LAYER_BEATS=bitnet_layer_pkg::LAYER_STRIDE_BYTES/16;
    // Per-channel images: only channel port c may read channel c's window, nothing
    // may write any window, and every channel must be read.
    integer channel_reads[0:31];
    initial for(integer c=0;c<32;c++) channel_reads[c]=0;
    always @(posedge clk) if(CHANNEL_STRIDE!=0) for(integer p=0;p<BUS;p++) begin
        if(bus_arvalid[p] && bus_arready[p] && {1'b0,bus_araddr[p]}>={1'b0,CHANNEL_BASE} &&
           {1'b0,bus_araddr[p]}<41'(CHANNEL_BASE)+41'(MVM_PORTS)*41'(CHANNEL_STRIDE)) begin
            if(p<4 || (bus_araddr[p]-CHANNEL_BASE)/CHANNEL_STRIDE!=40'(p-4))
                $fatal(1,"Port %0d read channel window at %h",p,bus_araddr[p]);
            channel_reads[p-4]++;
        end
        if(bus_awvalid[p] && {1'b0,bus_awaddr[p]}>={1'b0,CHANNEL_BASE} &&
           {1'b0,bus_awaddr[p]}<41'(CHANNEL_BASE)+41'(MVM_PORTS)*41'(CHANNEL_STRIDE))
            $fatal(1,"Port %0d wrote channel window at %h",p,bus_awaddr[p]);
    end
    localparam logic [39:0] MODEL=40'(bitnet_board_pkg::DDR_BASE+bitnet_layer_pkg::LAYER0_OFFSET);
    localparam logic [127:0] CANARY=128'hbc80bc80bc80bc80bc80bc80bc80bc80;
    logic [127:0] expected[0:92159],inputs[0:1599],model_original[0:LAYER_BEATS-1];
    logic [39:0] current_y;
    integer lengths[0:17]='{2560,2560,640,640,2560,640,2560,2560,2560,2560,2560,6912,6912,6912,6912,6912,2560,2560};
    integer offsets[0:17]='{'h0,'h2000,'h4000,'h4800,'h2000,'h4000,'h6000,'h8000,'ha000,
                           'hc000,'he000,'h10000,'h14000,'h18000,'h1c000,'h20000,'h24000,0};
    integer local_stages=0;
    function automatic integer index_of(input logic [39:0] address);
        index_of=(address>>4)&MASK;
    endfunction
    task automatic compare_beat(input logic [39:0] address,input logic [127:0] gold);
        logic [127:0] actual;
        actual=memory.memory[index_of(address)];
        if(actual!==gold) $fatal(1,"Layer data mismatch token=%0d stage=%0d addr=%h actual=%h expected=%h",
                                 token,completed_stages-1,address,actual,gold);
    endtask
    task automatic cache_check;
        for(integer kv=0;kv<2;kv++) for(integer h=0;h<5;h++) begin
            for(integer p=0;p<=token;p++) for(integer beat=0;beat<16;beat++)
                compare_beat(CACHE+((kv*5+h)*4096+p)*256+beat*16,
                             expected[((kv==0 ? 5 : 3)*5+p)*1024+h*16+beat]);
            // The next slot and final slot stay invalid and untouched.
            for(integer beat=0;beat<16;beat++) begin
                compare_beat(CACHE+((kv*5+h)*4096+token+1)*256+beat*16,CANARY);
                compare_beat(CACHE+((kv*5+h)*4096+4095)*256+beat*16,CANARY);
            end
        end
    endtask
    always @(posedge clk) begin
        ticks++;
        if(ticks>100000000) $fatal(1,"Layer DMA timeout");
        if(resetn) begin
            if((vec_busy && mv_busy) || (vec_busy && attn_busy) || (mv_busy && attn_busy))
                $fatal(1,"Overlapping DMA engines");
            if(previous_owner!=owner && (memory.rc || memory.wc || memory.bc || (|bus_rvalid) || (|bus_bvalid)))
                $fatal(1,"Memory ownership changed with outstanding traffic");
            reads+=$countones(bus_rvalid & bus_rready);
            writes+=$countones(bus_wvalid & bus_wready);
            if(stage_done) begin
                if(completed_stages!=local_stages+1 || vec_busy || mv_busy || attn_busy ||
                   memory.rc || memory.wc || memory.bc) $fatal(1,"Premature stage completion");
                for(integer beat=0;beat<lengths[local_stages]/8;beat++)
                    compare_beat((local_stages==17 ? current_y : W+offsets[local_stages])+beat*16,
                                 expected[(local_stages*5+token)*1024+beat]);
                if(local_stages==6) cache_check();
                verified_elements+=lengths[local_stages]; verified_stages++; local_stages++;
                $display("MATCH: token=%0d stage=%0d BF16 elements=%0d cycles=%0d",token,local_stages-1,
                         lengths[local_stages-1],cycles);
            end
        end
        previous_owner=owner;
    end
    task automatic aw(input [15:0] address);
        @(negedge clk);
        s_axi_awaddr = address;
        s_axi_awvalid = 1;
        do @(posedge clk); while (!s_axi_awready);
        @(negedge clk);
        s_axi_awvalid = 0;
    endtask
    task automatic wd(input [31:0] data, input [3:0] strb);
        @(negedge clk);
        s_axi_wdata = data;
        s_axi_wstrb = strb;
        s_axi_wvalid = 1;
        do @(posedge clk); while (!s_axi_wready);
        @(negedge clk);
        s_axi_wvalid = 0;
    endtask
    task automatic write_reg(input [15:0] address, input [31:0] data,
                             input [3:0] strb = 15, input integer order = 0,
                             input [1:0] response = 0);
        if (order == 0) begin aw(address); wd(data, strb); end
        else if (order == 1) begin wd(data, strb); aw(address); end
        else fork aw(address); wd(data, strb); join
        wait(s_axi_bvalid);
        repeat (3) begin
            @(negedge clk);
            if (!s_axi_bvalid || s_axi_bresp !== response || s_axi_awready || s_axi_wready)
                $fatal(1, "Write response/backpressure mismatch at %h", address);
        end
        s_axi_bready = 1;
        @(negedge clk);
        s_axi_bready = 0;
    endtask
    task automatic read_reg(input [15:0] address, output [31:0] data,
                            input [1:0] response = 0);
        @(negedge clk);
        s_axi_araddr = address;
        s_axi_arvalid = 1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk);
        s_axi_arvalid = 0;
        wait(s_axi_rvalid);
        data = s_axi_rdata;
        repeat (3) begin
            @(negedge clk);
            if (!s_axi_rvalid || s_axi_rresp !== response || s_axi_rdata !== data)
                $fatal(1, "Read response unstable/wrong at %h", address);
            if (address == 16'h005c && response == 0 && !dut.dot_out_valid)
                $fatal(1, "Result popped before R channel acceptance");
        end
        s_axi_rready = 1;
        @(negedge clk);
        s_axi_rready = 0;
    endtask


    task automatic reset_all;
        @(negedge clk); resetn=0; cmd_valid=0; ack=0; fault_stage=-1; fault_kind=0;
        repeat(4) @(negedge clk); #1; resetn=1;
        @(negedge clk); #1;
        if(busy || done || faulted || !cmd_ready) $fatal(1,"Bad layer reset");
    endtask
    task automatic prepare_buffers;
        for(integer i=0;i<'h26000/16;i++) memory.memory[index_of(W+i*16)]=CANARY;
        for(integer i=0;i<320;i++) begin
            memory.memory[index_of(X+i*16)]=inputs[token*320+i];
            memory.memory[index_of(Y+i*16)]=CANARY;
        end
        memory.memory[index_of(X-16)]=CANARY; memory.memory[index_of(X+5120)]=CANARY;
        memory.memory[index_of(Y-16)]=CANARY; memory.memory[index_of(Y+5120)]=CANARY;
    endtask
    task automatic address_reg(input logic [15:0] regaddr,input logic [39:0] address);
        write_reg(regaddr,address[31:0]); write_reg(regaddr+4,{24'd0,address[39:32]});
    endtask
    task automatic start(input integer clear,l,p);
        current_y=token%2 ? X : Y;
        address_reg('h508,X); address_reg('h510,current_y); address_reg('h518,W);
        write_reg('h520,l); write_reg('h524,p);
        local_stages=0; before_reads=reads; before_writes=writes;
        write_reg('h500,clear ? 3 : 1,15,commands%3);
    endtask
    task automatic conflicts;
        logic [31:0] status;
        if(!busy) $fatal(1,"Conflict test requires a running layer");
        write_reg('h700,1,15,0,2); write_reg('h73c,1);
        write_reg('h800,1,15,0,2); write_reg('h808,1,15,0,2);
        write_reg('h500,1,15,0,2); write_reg('h500,3,15,1,2);
        write_reg('h100,0,15,0,2); write_reg('h200,1,15,1,2);
        write_reg('h300,1,15,2,2); write_reg('h400,1,15,0,2);
        write_reg('h130,1,15,0,2); write_reg('h238,1,15,1,2);
        write_reg('h338,1,15,2,2); write_reg('h440,1,15,0,2);
        write_reg('h538,1);
        read_reg('h18,status);
        if(status || irq || !busy) $fatal(1,"Child IRQ leaked during layer ownership");
        // Queued public configuration must not alter an active descriptor.
        address_reg('h508,0); address_reg('h510,0); address_reg('h518,0);
        write_reg('h520,63); write_reg('h524,8191);
        write_reg('h220,0); write_reg('h240,'1); write_reg('h320,0); write_reg('h428,0);
        write_reg('h100,0,0); write_reg('h200,1,0); write_reg('h300,1,0); write_reg('h400,1,0);
    endtask
    task automatic run_conflicts;
        for(integer s=0;s<18;s++) if(s==0 || s==1 || s==6 || s==11 || s==17) begin
            wait(active_stage==s && busy); conflicts();
        end
    endtask
    task automatic stale_completions;
        logic [31:0] status;
        write_reg('h110,0); write_reg('h220,0); write_reg('h320,0); write_reg('h428,0);
        write_reg('h100,3); write_reg('h200,1); write_reg('h300,1); write_reg('h400,1);
        read_reg('h18,status);
        if(status!=60 || !irq) $fatal(1,"Failed to seed old DMA completions");
    endtask
    task automatic admission_tests;
        logic [31:0] status;
        for(integer i=0;i<8192;i++) memory.memory[index_of(SCRATCH+'h60000+i*16)]=CANARY;
        for(integer i=0;i<4096;i++) memory.memory[index_of(SCRATCH+'h80000+i*16)]=128'h79797979797979797979797979797979;
        // Both layer execution and clear require every real DMA engine idle.
        for(integer e=0;e<4;e++) begin
            case(e)
                0: begin address_reg('h108,SCRATCH+'h60000); write_reg('h110,8192); write_reg('h100,1); end
                1: begin
                    address_reg('h208,SCRATCH+'h60000); address_reg('h210,SCRATCH+'h80000);
                    address_reg('h218,SCRATCH+'ha0000); write_reg('h220,{16'd64,16'd2560}); write_reg('h23c,0);
                    write_reg('h200,1);
                end
                2: begin
                    address_reg('h308,SCRATCH+'h60000); address_reg('h318,SCRATCH+'ha0000);
                    write_reg('h320,6912); write_reg('h300,1);
                end
                3: begin
                    address_reg('h408,SCRATCH+'h70000); address_reg('h410,SCRATCH+'h70000);
                    address_reg('h418,SCRATCH+'h70000); address_reg('h420,SCRATCH+'ha0000);
                    write_reg('h428,1); write_reg('h42c,0); write_reg('h400,1);
                end
            endcase
            if(!(ddr_busy || mv_busy || vec_busy || attn_busy)) $fatal(1,"Admission peer not busy");
            if(MVM_PORTS==4) begin
                if(e==1) begin
                    if(!mv_busy) $fatal(1,"Projection finished before ownership probe");
                    write_reg('h300,1,15,0,2);
                    if(!mv_busy) $fatal(1,"Projection finished before attention probe");
                    write_reg('h400,1,15,1,2);
                    if(vec_busy || attn_busy) $fatal(1,"Projection allowed conflicting engine");
                end else if(e==2 || e==3) begin
                    if(!(vec_busy || attn_busy)) $fatal(1,"Peer finished before projection probe");
                    write_reg('h200,1,15,1,2);
                    if(mv_busy) $fatal(1,"Peer allowed conflicting projection");
                end
            end
            write_reg('h500,1,15,0,2); write_reg('h500,3,15,1,2);
            write_reg('h800,1,15,0,2); write_reg('h808,1,15,0,2);
            write_reg('h700,1,15,0,2);
            read_reg('h504,status); if(status || busy) $fatal(1,"Busy engine granted layer ownership");
            do read_reg('h104+e*'h100,status); while(!status[1]);
            case(e)
                0: write_reg('h130,1);
                1: write_reg('h238,1);
                2: write_reg('h338,1);
                3: write_reg('h440,1);
            endcase
        end
    endtask
    task automatic finish(input integer error,stages);
        logic [31:0] status;
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[5:0] || completed_stages!=stages || local_stages!=stages ||
           vec_busy || mv_busy || attn_busy || vec_done || mv_done || attn_done ||
           memory.rc || memory.wc || memory.bc || (|bus_rvalid) || (|bus_bvalid))
            $fatal(1,"Layer DMA completion error=%h vec=%h mv=%h mh=%h cache=%h copy=%h attn=%h stages=%0d",
                   errors,vector_errors,matvec_errors,multihead_errors,cache_errors,copy_errors,attention_errors,completed_stages);
        if((error==1 || error==2 || error==32 || (error==0 && stages==0)) &&
           (reads!=before_reads || writes!=before_writes)) $fatal(1,"Invalid/clear command issued DMA");
        if((error>=4 && !faulted) || (error<4 && faulted)) $fatal(1,"Incorrect layer fault state");
        compare_beat(X-16,CANARY); compare_beat(X+5120,CANARY);
        compare_beat(Y-16,CANARY); compare_beat(Y+5120,CANARY);
        // Every gap between workspace outputs must preserve its canaries.
        for(integer s=0;s<17;s++) if(s!=4 && s!=5) begin
            compare_beat(W+offsets[s]+lengths[s]*2,CANARY);
        end
        commands++;
        $display("LAYER: command=%0d error=%0d stages=%0d cycles=%0d reads=%0d writes=%0d",
                 commands,error,stages,cycles,reads-before_reads,writes-before_writes);
        read_reg('h504,status);
        if(status!==((error<<3)|(error>=4 ? 4 : 0)|2)) $fatal(1,"Layer MMIO status mismatch");
        read_reg('h52c,status);
        if(status[12:8]!=stages || status[4:0]!=active_stage) $fatal(1,"Layer stage register mismatch");
        read_reg('h530,status);
        if(status!=={7'd0,matvec_errors,9'd0,vector_errors}) $fatal(1,"Layer engine detail mismatch");
        read_reg('h534,status);
        if(status!=={2'd0,attention_errors,1'd0,copy_errors,5'd0,cache_errors,4'd0,multihead_errors})
            $fatal(1,"Layer attention detail mismatch");
        read_reg('h18,status); if(status!=64 || !irq) $fatal(1,"Layer-only IRQ missing");
        write_reg('h538,1,0); if(!irq) $fatal(1,"Zero strobe cleared layer IRQ");
        write_reg('h538,1); if(irq) $fatal(1,"Layer IRQ not acknowledged");
        if(done || errors || vector_errors || matvec_errors || multihead_errors ||
           cache_errors || copy_errors || attention_errors) $fatal(1,"Status ACK failed");
        if(error>=4 && !faulted) $fatal(1,"ACK recovered a faulted context");
    endtask
    task automatic clear_all;
        start(1,63,8191); finish(0,0);
        // Test fixture initialization of invalid DDR; no arithmetic or valid
        // prefix is supplied by the host. The controller performs all appends.
        for(integer i=0;i<10485760/16;i++) memory.memory[index_of(CACHE+i*16)]=CANARY;
    endtask
    initial begin
        $readmemh("resident.hex",memory.memory);
        if(CHANNEL_STRIDE!=0) $readmemh("channels.hex",memory.memory);
        $readmemh("expected.hex",expected);
        $readmemh("input.hex",inputs);
        for(integer i=0;i<LAYER_BEATS;i++) model_original[i]=memory.memory[index_of(MODEL+i*16)];
        prepare_buffers(); reset_all(); write_reg('h14,124); admission_tests();
        if($test$plusargs("OWNERSHIP_ONLY")) begin
            if(memory.rc || memory.wc || memory.bc || ddr_busy || mv_busy || vec_busy || attn_busy)
                $fatal(1,"Standalone ownership tests left work active");
            $display("PASS: standalone projection ownership conflicts and all-peer drain");
            $display("PASS: 0 layer commands; standalone ownership-only run");
            $finish;
        end
        clear_all();
        for(integer p=0;p<5;p++) begin
            token=p; prepare_buffers(); stale_completions(); start(0,0,p); run_conflicts(); finish(0,18);
        end
        start(0,0,4); finish(2,0);
        start(0,0,6); finish(2,0);
        start(0,30,0); finish(1,0);
        clear_all(); token=0; prepare_buffers(); fault_stage=0; fault_kind=1;
        start(0,0,0); finish(4,0);
        if(!faulted) $fatal(1,"Vector read error did not fault layer");
        start(0,0,0); finish(32,0); fault_stage=-1; clear_all();
        prepare_buffers(); fault_stage=1; fault_kind=3;
        start(0,0,0); finish(8,1);
        if(writes-before_writes!=320) $fatal(1,"Failed resident scalar read wrote projection output");
        start(0,0,0); finish(32,0); fault_stage=-1; clear_all();
        prepare_buffers(); start(0,0,0); finish(0,18);
        token=1; prepare_buffers(); fault_stage=17; fault_kind=2;
        start(0,0,1); finish(4,17);
        start(0,0,1); finish(32,0); fault_stage=-1; clear_all();
        for(integer i=0;i<LAYER_BEATS;i++) compare_beat(MODEL+i*16,model_original[i]);
        if(CHANNEL_STRIDE!=0) for(integer c=0;c<MVM_PORTS;c++) begin
            $display("CHANNEL: %0d read_bursts=%0d",c,channel_reads[c]);
            if(channel_reads[c]==0) $fatal(1,"Channel %0d image never read",c);
        end
        $display("VERIFIED: %0d stages / %0d BF16 intermediate elements",verified_stages,verified_elements);
        $display("PASS: %0d layer commands, real resident weights/scales, full intermediate comparisons, cache, aliases, AXI-Lite ownership/IRQs and AXI faults",commands);
        $finish;
    end
endmodule
