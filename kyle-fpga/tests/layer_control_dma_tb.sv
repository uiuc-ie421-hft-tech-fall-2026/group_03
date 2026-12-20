`timescale 1ns / 1ps
module layer_control_dma_tb #(parameter integer GROUP_HEADS=1, MVM_PORTS=2, SHARED_QUANT=0);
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
    logic [3:0] [39:0] bus_araddr;
    logic [3:0] [7:0] bus_arlen;
    logic [3:0] [2:0] bus_arsize;
    logic [3:0] [1:0] bus_arburst;
    logic [3:0] [5:0] bus_arid;
    logic [3:0] [3:0] bus_arcache;
    logic [3:0] [2:0] bus_arprot;
    logic [3:0]  bus_arlock;
    logic [3:0] [3:0] bus_arqos;
    logic [3:0]  bus_arvalid;
    logic [3:0]  bus_arready;
    logic [3:0] [127:0] bus_rdata;
    logic [3:0] [1:0] bus_rresp;
    logic [3:0] [5:0] bus_rid;
    logic [3:0]  bus_rlast;
    logic [3:0]  bus_rvalid;
    logic [3:0]  bus_rready;
    logic [3:0] [39:0] bus_awaddr;
    logic [3:0] [7:0] bus_awlen;
    logic [3:0] [2:0] bus_awsize;
    logic [3:0] [1:0] bus_awburst;
    logic [3:0] [5:0] bus_awid;
    logic [3:0] [3:0] bus_awcache;
    logic [3:0] [2:0] bus_awprot;
    logic [3:0]  bus_awlock;
    logic [3:0] [3:0] bus_awqos;
    logic [3:0]  bus_awvalid;
    logic [3:0]  bus_awready;
    logic [3:0] [127:0] bus_wdata;
    logic [3:0] [15:0] bus_wstrb;
    logic [3:0]  bus_wlast;
    logic [3:0]  bus_wvalid;
    logic [3:0]  bus_wready;
    logic [3:0] [1:0] bus_bresp;
    logic [3:0] [5:0] bus_bid;
    logic [3:0]  bus_bvalid;
    logic [3:0]  bus_bready;
    bitnet_control #(.GROUP_HEADS(GROUP_HEADS),.MVM_PORTS(MVM_PORTS),.SHARED_QUANT(SHARED_QUANT)) dut (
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
    axi_multiport_test_memory #(.ADDRESS_BITS(22)) memory (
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
        $display("VERIFIED: %0d stages / %0d BF16 intermediate elements",verified_stages,verified_elements);
        $display("PASS: %0d layer commands, real resident weights/scales, full intermediate comparisons, cache, aliases, AXI-Lite ownership/IRQs and AXI faults",commands);
        $finish;
    end
endmodule
