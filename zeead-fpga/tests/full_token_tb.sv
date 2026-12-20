`timescale 1ns / 1ps
// CHANNEL_*_PAGES (4 KiB units, 0 = off): per-channel weight images at
// CHANNEL_BASE+c*CHANNEL_STRIDE, loaded from channelNN_be.bin
// (tools/sim_full_token.py --channel-images, which also raises ADDRESS_BITS).
// BANK_BITS (0 = one array): split the test memory into two 2^BANK_BITS-beat banks.
// xsim corrupts a single array above 2^27 beats (2 GB), so a 4 GB memory needs it.
module full_token_tb #(parameter integer GROUP_HEADS=1, MVM_PORTS=2, SHARED_QUANT=0,
                       ADDRESS_BITS=27, BANK_BITS=0, CHANNEL_BASE_PAGES=0, CHANNEL_STRIDE_PAGES=0,
                       VECTOR_LANES=1, HEAD_INT8=0, WEIGHT_PREFETCH=0,
                       WEIGHTED_DIMENSIONS=4);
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
                     .CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE),
                     .VECTOR_LANES(VECTOR_LANES),.HEAD_INT8(HEAD_INT8),.WEIGHT_PREFETCH(WEIGHT_PREFETCH),
                     .WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS),
                     .MUL_STYLE(CHANNEL_STRIDE != 0 ? "lut" : "dsp")) dut (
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
    axi_multiport_test_memory #(.PORTS(BUS),.ADDRESS_BITS(ADDRESS_BITS),.BANK_BITS(BANK_BITS)) memory (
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


    // Whole 2 GB reservation (model, KV cache, scratch) as one 2^27-beat memory.
    localparam integer BEATS=bitnet_model_pkg::MODEL_BYTES/16;
    // Per-channel images: channel port c reads only its own window, or single
    // beats (matvec scales) from the contiguous model; nothing else reads a
    // window and nothing writes one. Every channel must be read.
    localparam logic [40:0] MODEL_LO=41'(bitnet_board_pkg::DDR_BASE),MODEL_HI=MODEL_LO+41'(bitnet_model_pkg::MODEL_BYTES);
    localparam logic [40:0] WINDOW_LO=41'(CHANNEL_BASE),WINDOW_HI=WINDOW_LO+41'(MVM_PORTS)*41'(CHANNEL_STRIDE);
    integer channel_reads[0:31],channel_image_beats;
    initial for(integer c=0;c<32;c++) channel_reads[c]=0;
    always @(posedge clk) if(CHANNEL_STRIDE!=0) for(integer p=0;p<BUS;p++) begin
        if(bus_arvalid[p] && bus_arready[p]) begin
            if({1'b0,bus_araddr[p]}>=WINDOW_LO && {1'b0,bus_araddr[p]}<WINDOW_HI) begin
                if(p<4 || (bus_araddr[p]-CHANNEL_BASE)/CHANNEL_STRIDE!=40'(p-4))
                    $fatal(1,"Port %0d read channel window at %h",p,bus_araddr[p]);
                if((bus_araddr[p]-CHANNEL_BASE)%CHANNEL_STRIDE+((40'(bus_arlen[p])+1)<<4)>40'(channel_image_beats)*16)
                    $fatal(1,"Port %0d read past the end of channel image %0d at %h len %0d",p,p-4,bus_araddr[p],bus_arlen[p]);
                channel_reads[p-4]++;
            end else if(p>=4 && {1'b0,bus_araddr[p]}>=MODEL_LO && {1'b0,bus_araddr[p]}<MODEL_HI && bus_arlen[p]!=0)
                $fatal(1,"Channel port %0d burst-read the contiguous model at %h",p,bus_araddr[p]);
        end
        if(bus_awvalid[p] && {1'b0,bus_awaddr[p]}<WINDOW_HI &&
           {1'b0,bus_awaddr[p]}+((41'(bus_awlen[p])+41'd1)<<bus_awsize[p])>WINDOW_LO)
            $fatal(1,"Port %0d wrote channel window at %h len %0d",p,bus_awaddr[p],bus_awlen[p]);
    end
    // Per-channel runs poison every contiguous *_proj.weight range with 0xFF.
    // Fatal on any accepted write burst that overlaps one (whole burst extent,
    // not just its start), so a stray write is named at the write, not at a
    // later invalid radix-3 read. Ranges are model offsets from sim_full_token.
    logic [39:0] poison_bounds[0:1023];
    integer poison_count=0;
    initial if($value$plusargs("POISON_RANGES=%d",poison_count)) begin
        if(poison_count<1 || poison_count>512) $fatal(1,"POISON_RANGES=%0d out of range",poison_count);
        $readmemh("poison_ranges.hex",poison_bounds,0,2*poison_count-1);
        for(integer r=0;r<poison_count;r++)
            if(poison_bounds[2*r]===40'bx || poison_bounds[2*r+1]<=poison_bounds[2*r])
                $fatal(1,"Bad poison range %0d",r);
        $display("POISON: guarding %0d contiguous projection ranges, %h..%h",poison_count,
                 MODEL_LO[39:0]+poison_bounds[0],MODEL_LO[39:0]+poison_bounds[2*poison_count-1]);
    end
    always @(posedge clk) if(poison_count!=0) for(integer p=0;p<BUS;p++)
        if(bus_awvalid[p] && bus_awready[p]) begin
            logic [40:0] lo,hi;
            lo={1'b0,bus_awaddr[p]};
            hi=lo+((41'(bus_awlen[p])+41'd1)<<bus_awsize[p]);
            for(integer r=0;r<poison_count;r++)
                if(lo<MODEL_LO+41'(poison_bounds[2*r+1]) && hi>MODEL_LO+41'(poison_bounds[2*r]))
                    $fatal(1,"POISON: port %0d wrote poisoned projection range %0d (%h..%h) with burst at %h len %0d size %0d",
                           p,r,MODEL_LO[39:0]+poison_bounds[2*r],MODEL_LO[39:0]+poison_bounds[2*r+1],
                           bus_awaddr[p],bus_awlen[p],bus_awsize[p]);
        end
    // ---------------------------------------------------------------------------
    // Embedding monitor (diagnosis of the per-channel position-1 fault). Prints the
    // same block for every embedding: the command, every AXI transaction on any port
    // while it runs (address, len, size, region, per-beat response and data), and the
    // embedding / vector_dma / decoder error bits sampled as they assert, before the
    // generation controller's ack clears them. Pure observation: drives nothing.
    // ---------------------------------------------------------------------------
    localparam logic [40:0] MEM_BYTES=41'(1)<<(ADDRESS_BITS+4);
    localparam logic [40:0] KV_LO=41'(bitnet_board_pkg::DDR_BASE)+41'(bitnet_model_pkg::KV_OFFSET),
                            KV_HI=KV_LO+41'(bitnet_model_pkg::KV_BYTES),
                            SCR_LO=bitnet_board_pkg::SCRATCH_BASE,
                            SCR_HI=bitnet_board_pkg::SCRATCH_BASE+bitnet_board_pkg::SCRATCH_BYTES;
    function automatic string region(input logic [40:0] a);
        string s;
        if(a>=MODEL_LO && a<MODEL_HI) s=$sformatf("MODEL+%h",a-MODEL_LO);
        else if(a>=KV_LO && a<KV_HI) s=$sformatf("KV+%h",a-KV_LO);
        else if(a>=SCR_LO && a<SCR_HI) s=$sformatf("SCRATCH+%h",a-SCR_LO);
        else if(CHANNEL_STRIDE!=0 && a>=WINDOW_LO && a<WINDOW_HI)
            s=$sformatf("CH%0d+%h",(a-WINDOW_LO)/CHANNEL_STRIDE,(a-WINDOW_LO)%CHANNEL_STRIDE);
        else s="UNMAPPED-GAP";
        if(a>=MEM_BYTES) s={s,$sformatf(" ALIAS(memory wraps to %h)",a&(MEM_BYTES-1))};
        return s;
    endfunction
    // The test memory's own verdict for a request, mirroring its checks. It $fatals on
    // the first three and silently wraps addresses beyond its size (ALIAS).
    function automatic string verdict(input logic [39:0] a,input logic [7:0] len,input logic [2:0] size);
        logic [40:0] e={1'b0,a}+((41'(len)+1)<<size);
        if({1'b0,a}<41'(bitnet_board_pkg::DDR_BASE) || e>bitnet_board_pkg::DDR_LIMIT) return "MEMORY-WOULD-FATAL(out of DDR window)";
        if(a[3:0]!=0 || size!=4) return "MEMORY-WOULD-FATAL(alignment/size)";
        if(int'(a[11:0])+(int'(len)+1)*16>4096) return "MEMORY-WOULD-FATAL(4K crossing)";
        if(e>MEM_BYTES) return "MEMORY-ALIASES(beyond test memory, wraps silently)";
        return "memory ok";
    endfunction
    initial begin
        #1;
        $display("MAP: ADDRESS_BITS=%0d MASK=%h beats, test memory bytes 0..%h",ADDRESS_BITS,(64'(1)<<ADDRESS_BITS)-1,MEM_BYTES);
        $display("MAP: DDR_BASE=%h DDR_LIMIT=%h (package)",bitnet_board_pkg::DDR_BASE,bitnet_board_pkg::DDR_LIMIT);
        $display("MAP: MODEL_LO=%h MODEL_HI=%h (embedding table %h..%h)",MODEL_LO,MODEL_HI,
                 MODEL_LO+41'h1000,MODEL_LO+41'h1000+41'd128256*41'd5120);
        $display("MAP: KV_LO=%h KV_HI=%h",KV_LO,KV_HI);
        $display("MAP: SCRATCH_LO=%h SCRATCH_HI=%h (PING %h PONG %h RESULT %h)",SCR_LO,SCR_HI,
                 SCR_LO+41'h40000,SCR_LO+41'h42000,SCR_LO+41'h44000);
        $display("MAP: CHANNEL_BASE=%h CHANNEL_STRIDE=%h WINDOW_LO=%h WINDOW_HI=%h (image size in the LOADED line)",
                 CHANNEL_BASE,CHANNEL_STRIDE,WINDOW_LO,WINDOW_HI);
        if(MODEL_HI>KV_LO) $display("MAP: OVERLAP model/KV");
        if(KV_HI>SCR_LO) $display("MAP: OVERLAP KV/scratch");
        if(CHANNEL_STRIDE!=0 && SCR_HI>WINDOW_LO) $display("MAP: OVERLAP scratch/window");
        if(CHANNEL_STRIDE!=0 && WINDOW_HI>MEM_BYTES) $display("MAP: WINDOW beyond test memory");
        if(SCR_HI>MEM_BYTES) $display("MAP: SCRATCH beyond test memory");
    end
    integer emb_n=0,emb_open=0,emb_rbeats[0:31],emb_wbeats[0:31];
    logic [31:0] emb_token;
    logic [5:0] mon_dc_errors=0; logic mon_dc_faulted=0;
    logic [1:0] mon_emb_errors=0; logic [6:0] mon_emb_copy=0,mon_vec_errors=0;
    always @(posedge clk) if(resetn) begin
        // window opens when the decoder hands the embedding controller a command
        if(dut.layer.seq_emb_cmd_valid && dut.layer.seq_emb_cmd_ready) begin
            emb_n++; emb_open=1; emb_token=dut.layer.seq_emb_token;
            for(integer p=0;p<32;p++) begin emb_rbeats[p]=0; emb_wbeats[p]=0; end
            $display("EMB[%0d] ===== begin at cycle %0d: token=%0d position=%0d y_addr=%h (%s) valid_descriptor=%0d",
                     emb_n,$time/10,dut.layer.seq_emb_token,dut.layer.sequence_control.position,
                     dut.layer.seq_emb_y_addr,region({1'b0,dut.layer.seq_emb_y_addr}),dut.layer.embedding.valid_descriptor);
            $display("EMB[%0d] state at begin: vec_busy=%0d mvm_busy=%0d attn_busy=%0d hc_busy=%0d ddr_busy=%0d vec.state=%0d",
                     emb_n,dut.vec_busy,dut.mvm_busy,dut.attn_busy,dut.hc_busy,dut.ddr_busy,dut.vec.state);
        end
        if(emb_open && dut.layer.copy_valid && dut.layer.copy_ready)
            $display("EMB[%0d] copy cmd: src=%h dst=%h length=%0d | expected src = DDR_BASE %h + 0x1000 + %0d*5120 (=%h) = %h %s | src %s | dst %s",
                     emb_n,dut.layer.copy_src,dut.layer.copy_dst,dut.layer.copy_length,
                     bitnet_board_pkg::DDR_BASE,emb_token,40'(emb_token)*40'd5120,
                     40'(bitnet_board_pkg::DDR_BASE)+40'h1000+40'(emb_token)*40'd5120,
                     dut.layer.copy_src===40'(bitnet_board_pkg::DDR_BASE)+40'h1000+40'(emb_token)*40'd5120 ? "MATCH" : "MISMATCH",
                     region({1'b0,dut.layer.copy_src}),region({1'b0,dut.layer.copy_dst}));
        if(emb_open && dut.vec.cmd_valid && dut.vec.cmd_ready)
            $display("EMB[%0d] vector_dma accepted: op=%0d length=%0d a=%h b=%h y=%h",
                     emb_n,dut.vec.cmd_op,dut.vec.cmd_length,dut.vec.cmd_a_addr,dut.vec.cmd_b_addr,dut.vec.cmd_y_addr);
        if(emb_open && dut.vec.done && dut.vec.errors!=0)
            $display("EMB[%0d] vector_dma errors=%02h (1 command, 2-16 core, 32 AXI read, 64 AXI write) descriptor_valid=%0d a_end=%h y_end=%h",
                     emb_n,dut.vec.errors,dut.vec.descriptor_valid,dut.vec.a_end,dut.vec.y_end);
        if(emb_open) for(integer p=0;p<BUS;p++) begin
            if(bus_arvalid[p] && bus_arready[p])
                $display("EMB[%0d] port %0d AR addr=%h len=%0d size=%0d burst=%0d | %s | %s",emb_n,p,bus_araddr[p],bus_arlen[p],
                         bus_arsize[p],bus_arburst[p],region({1'b0,bus_araddr[p]}),verdict(bus_araddr[p],bus_arlen[p],bus_arsize[p]));
            if(bus_rvalid[p] && bus_rready[p]) begin
                $display("EMB[%0d] port %0d R  beat %0d resp=%0d%s last=%0d data=%h",emb_n,p,emb_rbeats[p],bus_rresp[p],
                         bus_rresp[p]!=0 ? " NOT-OKAY" : "",bus_rlast[p],bus_rdata[p]);
                emb_rbeats[p]++;
            end
            if(bus_awvalid[p] && bus_awready[p])
                $display("EMB[%0d] port %0d AW addr=%h len=%0d size=%0d burst=%0d | %s | %s",emb_n,p,bus_awaddr[p],bus_awlen[p],
                         bus_awsize[p],bus_awburst[p],region({1'b0,bus_awaddr[p]}),verdict(bus_awaddr[p],bus_awlen[p],bus_awsize[p]));
            if(bus_wvalid[p] && bus_wready[p]) emb_wbeats[p]++;
            if(bus_bvalid[p] && bus_bready[p])
                $display("EMB[%0d] port %0d B  resp=%0d%s (after %0d W beats)",emb_n,p,bus_bresp[p],bus_bresp[p]!=0 ? " NOT-OKAY" : "",emb_wbeats[p]);
        end
        if(emb_open && dut.layer.seq_emb_done) begin
            $display("EMB[%0d] done: embedding errors=%0h (1 descriptor, 2 copy) copy_errors=%02h vec_done=%0d vec_errors=%02h decoder errors=%02h faulted=%0d",
                     emb_n,dut.layer.seq_emb_result_errors,dut.layer.emb_copy_errors,dut.vec.done,dut.vec.errors,
                     dut.layer.sequence_control.errors,dut.layer.sequence_control.faulted);
            for(integer p=0;p<BUS;p++) if(emb_rbeats[p] || emb_wbeats[p])
                $display("EMB[%0d] port %0d totals: %0d R beats, %0d W beats",emb_n,p,emb_rbeats[p],emb_wbeats[p]);
            $display("EMB[%0d] ===== end at cycle %0d",emb_n,$time/10);
            emb_open=0;
        end
        // error bits anywhere in the run, printed the cycle they change (before any ack clears them)
        if(dut.layer.seq_emb_result_errors!==mon_emb_errors || dut.layer.emb_copy_errors!==mon_emb_copy)
            $display("ERRWATCH cycle %0d: embedding errors %0h->%0h copy_errors %02h->%02h",$time/10,
                     mon_emb_errors,dut.layer.seq_emb_result_errors,mon_emb_copy,dut.layer.emb_copy_errors);
        if(dut.vec.errors!==mon_vec_errors)
            $display("ERRWATCH cycle %0d: vector_dma errors %02h->%02h (done=%0d)",$time/10,mon_vec_errors,dut.vec.errors,dut.vec.done);
        if(dut.layer.sequence_control.errors!==mon_dc_errors || dut.layer.sequence_control.faulted!==mon_dc_faulted)
            $display("ERRWATCH cycle %0d: decoder errors %02h->%02h faulted %0d->%0d active_stage=%0d",$time/10,
                     mon_dc_errors,dut.layer.sequence_control.errors,mon_dc_faulted,dut.layer.sequence_control.faulted,
                     dut.layer.sequence_control.active_stage);
        mon_emb_errors=dut.layer.seq_emb_result_errors; mon_emb_copy=dut.layer.emb_copy_errors;
        mon_vec_errors=dut.vec.errors; mon_dc_errors=dut.layer.sequence_control.errors; mon_dc_faulted=dut.layer.sequence_control.faulted;
    end
    // On a generation fault: the decoder's and layer controller's error fields, read
    // over AXI-Lite as a host would, so the failing stage is named in the log.
    task automatic dump_fault();
        logic [31:0] gstop,dstat,dtok,dpos,dstage,dvalid,derr,lstage,lmv,lattn;
        read_reg('h828,gstop); read_reg('h604,dstat); read_reg('h608,dtok); read_reg('h60c,dpos);
        read_reg('h614,dstage); read_reg('h618,dvalid); read_reg('h61c,derr);
        read_reg('h52c,lstage); read_reg('h530,lmv); read_reg('h534,lattn);
        $display("FAULT: generation stop_reason=%0d", gstop[2:0]);
        $display("FAULT: decoder errors=%02h (1 descriptor, 2 order, 4 embedding, 8 layer, 16 norm, 32 needs clear) faulted=%0d busy=%0d",
                 dstat[8:3], dstat[2], dstat[0]);
        $display("FAULT: decoder token=%0d position=%0d active_stage=%0d completed_layers=%0d valid_tokens=%0d",
                 dtok, dpos, dstage[5:0], dstage[13:8], dvalid[12:0]);
        $display("FAULT: embedding_errors=%0h (1 descriptor, 2 copy) layer_errors=%02h (1 descriptor, 2 order, 4 vector, 8 matvec, 16 multihead, 32 needs clear) norm_errors=%02h (vector_dma: 1 command, 2-16 core, 32 AXI read, 64 AXI write)",
                 derr[1:0], derr[13:8], derr[22:16]);
        $display("FAULT: layer active_stage=%0d completed_stages=%0d vector_errors=%02h matvec_errors=%03h",
                 lstage[4:0], lstage[12:8], lmv[6:0], lmv[24:16]);
        $display("FAULT: layer multihead_errors=%0h cache_errors=%0h copy_errors=%02h attention_errors=%02h",
                 lattn[3:0], lattn[10:8], lattn[22:16], lattn[29:24]);
    endtask
    integer fd,loaded,prompt_len,max_tokens,layers_done=0,generated=0,heads_done=0;
    logic [31:0] prompt[0:63],expected[0:63],status,tok,value;
    // ---------------------------------------------------------------------------
    // Loading and load-time integrity check.
    // ---------------------------------------------------------------------------
    // $fread a byte-reversed image (tools/sim_full_token.py) to a byte address, into
    // the bank that holds it. No image may straddle the two banks.
    task automatic load_image(input string name,input logic [39:0] at,input integer beats,output integer got);
        integer f;
        logic [39:0] first,last;
        first=at>>4; last=first+beats-1;
        f=$fopen(name,"rb");
        if(!f) $fatal(1,"Cannot open %s",name);
        if(BANK_BITS==0) got=$fread(memory.memory,f,int'(first),beats);
        else if(first[BANK_BITS]!==last[BANK_BITS]) $fatal(1,"%s at %h straddles the test memory banks",name,at);
        else if(first[BANK_BITS]) got=$fread(memory.memory_hi,f,int'(first&memory.BANK_MASK),beats);
        else got=$fread(memory.memory,f,int'(first&memory.BANK_MASK),beats);
        $fclose(f);
    endtask
    // One beat as the AXI read path sees it.
    function automatic logic [127:0] mem_beat(input logic [39:0] a);
        if(BANK_BITS==0) return memory.memory[(a>>4)&memory.MASK];
        return memory.peek(a);
    endfunction
    // One beat of an original (not byte-reversed) file, in AXI byte order. Reading
    // the originals keeps this check independent of the Python conversion.
    function automatic logic [127:0] file_beat(input integer f,input longint offset,input string name);
        logic [127:0] b,r;
        if($fseek(f,int'(offset),0)!=0 || $fread(b,f)!=16) $fatal(1,"INTEGRITY: cannot read %s at %h",name,offset);
        r={<<8{b}};
        return r;
    endfunction
    integer integrity_beats=0;
    task automatic expect_beat(input logic [39:0] a,input logic [127:0] want,input string what);
        logic [127:0] got;
        got=mem_beat(a);
        integrity_beats++;
        if(got!==want)
            $fatal(1,"INTEGRITY: %s at %h (%s): memory has %h, expected %h",what,a,region({1'b0,a}),got,want);
    endtask
    function automatic bit poisoned(input longint offset);
        for(integer r=0;r<poison_count;r++)
            if(offset>=longint'(poison_bounds[2*r]) && offset<longint'(poison_bounds[2*r+1])) return 1;
        return 0;
    endfunction
    // After every load, before reset. Catches loads landing somewhere other than
    // where they were aimed (wrap, alias, a later load overwriting an earlier one,
    // wrong poisoning) anywhere in the map, not just the one row that failed before.
    // Needs +MODEL_BIN (and +CHANNEL_DIR with images); +INTACT_RANGES optional.
    task automatic check_loaded_memory();
        string model_bin,channel_dir,name;
        integer mf,cf,n_intact=0;
        logic [39:0] base;
        longint o;
        logic [39:0] intact[0:2047];
        if(!$value$plusargs("MODEL_BIN=%s",model_bin)) begin
            $display("INTEGRITY: skipped (no +MODEL_BIN)");
            return;
        end
        mf=$fopen(model_bin,"rb");
        if(!mf) $fatal(1,"INTEGRITY: cannot open %s",model_bin);
        base=bitnet_board_pkg::DDR_BASE;
        // Whole model every 1 MiB, plus its last beat: poisoned beats read all ones,
        // every other beat equals model.bin.
        for(longint k=0;k<=longint'(BEATS)*16/(1<<20);k++) begin
            o=k*(1<<20);
            if(o>longint'(BEATS-1)*16) o=longint'(BEATS-1)*16;   // last sample is the model's last beat
            if(poisoned(o)) expect_beat(base+o,{128{1'b1}},"poisoned model beat (stride sample)");
            else expect_beat(base+o,file_beat(mf,o,model_bin),"model beat (stride sample)");
        end
        // Every poisoned range: first, middle, last beat read all ones.
        for(integer r=0;r<poison_count;r++) begin
            longint lo,hi;
            lo=poison_bounds[2*r]; hi=poison_bounds[2*r+1];
            expect_beat(base+lo,{128{1'b1}},$sformatf("poisoned range %0d first beat",r));
            expect_beat(base+lo+((hi-lo)/32)*16,{128{1'b1}},$sformatf("poisoned range %0d middle beat",r));
            expect_beat(base+hi-16,{128{1'b1}},$sformatf("poisoned range %0d last beat",r));
        end
        // Every tensor that must not be poisoned (norms, scales, embedding): first and last beat.
        if($value$plusargs("INTACT_RANGES=%d",n_intact)) begin
            if(n_intact<1 || n_intact>1024) $fatal(1,"INTACT_RANGES=%0d out of range",n_intact);
            $readmemh("intact_ranges.hex",intact,0,2*n_intact-1);
            for(integer r=0;r<n_intact;r++) begin
                longint lo,hi;   // beats holding the first and last byte (tensors are 16-byte aligned)
                lo=intact[2*r]&~40'hf; hi=(intact[2*r+1]-1)&~40'hf;
                if(poisoned(lo) || poisoned(hi)) $fatal(1,"INTEGRITY: intact range %0d overlaps poison",r);
                expect_beat(base+lo,file_beat(mf,lo,model_bin),$sformatf("intact tensor %0d first beat",r));
                expect_beat(base+hi,file_beat(mf,hi,model_bin),$sformatf("intact tensor %0d last beat",r));
            end
        end
        // Embedding rows of every token that will be embedded: all 320 beats.
        for(integer t=0;t<prompt_len+max_tokens-1;t++) begin
            logic [31:0] token;
            token=t<prompt_len ? prompt[t] : expected[t-prompt_len];
            for(integer b=0;b<320;b++) begin
                o=longint'('h1000)+longint'(token)*5120+b*16;
                expect_beat(base+o,file_beat(mf,o,model_bin),$sformatf("embedding row %0d beat %0d",token,b));
            end
        end
        // KV cache and scratch: nothing is loaded there, so every sample is still X.
        for(o=KV_LO;o<KV_HI;o+=1<<20) expect_beat(o,'x,"KV cache (must be unloaded)");
        for(o=SCR_LO;o<SCR_HI;o+=1<<16) expect_beat(o,'x,"scratch (must be unloaded)");
        $fclose(mf);
        // Channel images: first, middle, last beat and every 1 MiB, against channelNN.bin;
        // the beat after each image must still be unloaded (X in the 4-state bank, 0 in the 2-state one).
        if(CHANNEL_STRIDE!=0) begin
            if(!$value$plusargs("CHANNEL_DIR=%s",channel_dir)) $fatal(1,"INTEGRITY: +CHANNEL_DIR required with channel images");
            for(integer c=0;c<MVM_PORTS;c++) begin
                logic [39:0] at;
                logic [127:0] blank;
                name=$sformatf("%s/channel%02d.bin",channel_dir,c);
                cf=$fopen(name,"rb");
                if(!cf) $fatal(1,"INTEGRITY: cannot open %s",name);
                at=CHANNEL_BASE+c*CHANNEL_STRIDE;
                for(o=0;o<longint'(channel_image_beats)*16;o+=1<<20)
                    expect_beat(at+o,file_beat(cf,o,name),$sformatf("channel %0d image (stride sample)",c));
                o=(channel_image_beats/2)*16; expect_beat(at+o,file_beat(cf,o,name),$sformatf("channel %0d image middle beat",c));
                o=(channel_image_beats-1)*16; expect_beat(at+o,file_beat(cf,o,name),$sformatf("channel %0d image last beat",c));
                $fclose(cf);
                if(CHANNEL_STRIDE>40'(channel_image_beats)*16) begin
                    logic [39:0] past;
                    past=(at+40'(channel_image_beats)*16)>>4;
                    blank=(BANK_BITS!=0 && past[BANK_BITS]) ? 128'h0 : 'x;
                    expect_beat(at+40'(channel_image_beats)*16,blank,$sformatf("beat after channel %0d image (must be unloaded)",c));
                end
            end
        end
        $display("INTEGRITY: %0d beats match their sources (model stride, %0d poisoned ranges, %0d intact tensors, %0d embedding rows%s)",
                 integrity_beats,poison_count,n_intact,prompt_len+max_tokens-1,
                 CHANNEL_STRIDE!=0 ? $sformatf(", %0d channel images",MVM_PORTS) : "");
    endtask
    longint unsigned layer_start=0,head_start=0;
    // Progress: one line per decoder layer and per LM head pass, with cycle counts.
    always @(posedge clk) if(resetn) begin
        ticks++;
        if(stage_done && completed_stages==18) begin   // stage 17 (final residual) finished
            layers_done++;
            $display("PROGRESS: layer %0d done at cycle %0d (%0d cycles)",layers_done,ticks,ticks-layer_start);
            layer_start=ticks;
        end
        if(dut.hc_busy && head_start==0) head_start=ticks;
        if(!dut.hc_busy && head_start!=0) begin
            heads_done++;
            $display("PROGRESS: LM head pass %0d done at cycle %0d (%0d cycles)",heads_done,ticks,ticks-head_start);
            head_start=0; layer_start=ticks;
        end
    end
    initial begin
        $readmemh("prompt.hex",prompt);
        $readmemh("expected.hex",expected);
        if(!$value$plusargs("PROMPT_LEN=%d",prompt_len) || !$value$plusargs("MAX_TOKENS=%d",max_tokens))
            $fatal(1,"PROMPT_LEN and MAX_TOKENS plusargs required");
        // model_be.bin: model.bin with each 16-byte beat byte-reversed, so $fread's
        // big-endian fill puts byte 0 of a beat in bits 7:0 as the AXI model expects.
        load_image("model_be.bin",0,BEATS,loaded);
        if(loaded!=BEATS*16) $fatal(1,"Short model load: %0d bytes",loaded);
        $display("LOADED: %0d bytes of model image",loaded);
        if(CHANNEL_STRIDE!=0) begin
            if(!$value$plusargs("CHANNEL_BEATS=%d",channel_image_beats)) $fatal(1,"CHANNEL_BEATS plusarg required");
            for(integer c=0;c<MVM_PORTS;c++) begin
                load_image($sformatf("channel%02d_be.bin",c),CHANNEL_BASE+c*CHANNEL_STRIDE,channel_image_beats,loaded);
                if(loaded!=channel_image_beats*16) $fatal(1,"Short channel %0d load: %0d bytes",c,loaded);
            end
            $display("LOADED: %0d channel images of %0d bytes",MVM_PORTS,channel_image_beats*16);
        end
        check_loaded_memory();
        // +FAULT_STAGE=n: the memory answers SLVERR while the layer controller is in
        // stage n, so generation faults early. +EXPECT_CAUSE=1 then requires the
        // decoder's error fields to still hold the cause (U55C latch), =0 that they
        // are blank (KV260), and ends the test there.
        if($value$plusargs("FAULT_STAGE=%d",fault_stage)) fault_kind=1;
        @(negedge clk); resetn=0; repeat(4) @(negedge clk); #1; resetn=1; @(negedge clk);
        write_reg('h800,2);                           // clear context
        do read_reg('h804,status); while(status[0]);
        if(status[7:4]) $fatal(1,"Clear failed status=%h",status);
        write_reg('h82c,1);
        for(integer i=0;i<prompt_len;i++) write_reg('h808,prompt[i]);
        write_reg('h810,max_tokens);
        ticks=0; layer_start=0;
        write_reg('h800,1);                           // start
        while(generated<max_tokens) begin
            read_reg('h804,status);
            if(status[2] || status[7:4]) begin
                dump_fault();
                if(fault_kind!=0 && $value$plusargs("EXPECT_CAUSE=%d",value)) begin
                    logic [31:0] dstat,derr;
                    read_reg('h604,dstat); read_reg('h61c,derr);
                    $display("FAULT-CAUSE: %s (0x604=%h 0x61c=%h)",dstat[8:3]!=0 && derr!=0 ? "latched" : "blank",dstat,derr);
                    if((dstat[8:3]!=0 && derr!=0)!==value[0]) $fatal(1,"Fault cause %s, expected %s",
                        value[0] ? "blank" : "latched",value[0] ? "latched" : "blank");
                    $display("PASS: injected fault reported with the expected cause visibility");
                    $finish;
                end
                $fatal(1,"Generation fault status=%h",status);
            end
            if(status[3]) begin
                read_reg('h80c,tok);
                $display("TOKEN: %0d generated=%0d expected=%0d at cycle %0d",tok,generated,expected[generated],ticks);
                if(tok!==expected[generated]) $fatal(1,"Token mismatch: got %0d expected %0d",tok,expected[generated]);
                generated++;
            end else if(status[1]) break;
            else repeat(2000) @(negedge clk);
        end
        do read_reg('h804,status); while(!status[1]);
        read_reg('h820,value); $display("COUNT: %0d",value);
        read_reg('h824,value); $display("CYCLES: %0d operation cycles",value);
        read_reg('h828,value); $display("STOP: reason %0d",value);
        if(generated!=max_tokens) $fatal(1,"Generated %0d of %0d tokens",generated,max_tokens);
        if(CHANNEL_STRIDE!=0) for(integer c=0;c<MVM_PORTS;c++) begin
            $display("CHANNEL: %0d read_bursts=%0d",c,channel_reads[c]);
            if(channel_reads[c]==0) $fatal(1,"Channel %0d image never read",c);
        end
        $display("PASS: %0d generated tokens match the CPU reference, %0d layers, %0d LM head passes",generated,layers_done,heads_done);
        $finish;
    end
endmodule
