`timescale 1ns / 1ps
module layer_dma_tb #(parameter integer GROUP_HEADS=1);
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
    layer_controller #(.GROUP_HEADS(GROUP_HEADS)) dut(.*);
    localparam logic [39:0] SCRATCH=40'h852e75000,CACHE=40'h840275000;
    localparam logic [39:0] X=SCRATCH+40'h40000,Y=SCRATCH+40'h42000,W=SCRATCH;

    logic vec_busy,mv_busy,attn_busy,vec_ready_internal,mv_ready_internal,attn_ready_internal;
    integer ticks=0,commands=0,token=0,verified_stages=0,verified_elements=0;
    integer reads=0,writes=0,before_reads,before_writes;
    integer fault_stage=-1,fault_kind=0,previous_owner=0;
    wire [1:0] owner=(attn_busy || attn_cmd_valid) ? 2 : (mv_busy || mv_cmd_valid) ? 1 : 0;
    wire [1:0] memory_fault=active_stage==fault_stage ? fault_kind[1:0] : 0;
    assign vec_cmd_ready=vec_ready_internal && ticks%5!=0;
    assign mv_cmd_ready=mv_ready_internal && ticks%7!=0;
    assign attn_cmd_ready=attn_ready_internal && ticks%11!=0;
    logic [2:0] [39:0] bus_araddr;
    logic [39:0] mem_araddr;
    logic [2:0] [7:0] bus_arlen;
    logic [7:0] mem_arlen;
    logic [2:0] [2:0] bus_arsize;
    logic [2:0] mem_arsize;
    logic [2:0] [1:0] bus_arburst;
    logic [1:0] mem_arburst;
    logic [2:0] [5:0] bus_arid;
    logic [5:0] mem_arid;
    logic [2:0] [3:0] bus_arcache;
    logic [3:0] mem_arcache;
    logic [2:0] [2:0] bus_arprot;
    logic [2:0] mem_arprot;
    logic [2:0]  bus_arlock;
    logic  mem_arlock;
    logic [2:0] [3:0] bus_arqos;
    logic [3:0] mem_arqos;
    logic [2:0]  bus_arvalid;
    logic  mem_arvalid;
    logic [2:0]  bus_arready;
    logic  mem_arready;
    logic [2:0] [127:0] bus_rdata;
    logic [127:0] mem_rdata;
    logic [2:0] [1:0] bus_rresp;
    logic [1:0] mem_rresp;
    logic [2:0] [5:0] bus_rid;
    logic [5:0] mem_rid;
    logic [2:0]  bus_rlast;
    logic  mem_rlast;
    logic [2:0]  bus_rvalid;
    logic  mem_rvalid;
    logic [2:0]  bus_rready;
    logic  mem_rready;
    logic [2:0] [39:0] bus_awaddr;
    logic [39:0] mem_awaddr;
    logic [2:0] [7:0] bus_awlen;
    logic [7:0] mem_awlen;
    logic [2:0] [2:0] bus_awsize;
    logic [2:0] mem_awsize;
    logic [2:0] [1:0] bus_awburst;
    logic [1:0] mem_awburst;
    logic [2:0] [5:0] bus_awid;
    logic [5:0] mem_awid;
    logic [2:0] [3:0] bus_awcache;
    logic [3:0] mem_awcache;
    logic [2:0] [2:0] bus_awprot;
    logic [2:0] mem_awprot;
    logic [2:0]  bus_awlock;
    logic  mem_awlock;
    logic [2:0] [3:0] bus_awqos;
    logic [3:0] mem_awqos;
    logic [2:0]  bus_awvalid;
    logic  mem_awvalid;
    logic [2:0]  bus_awready;
    logic  mem_awready;
    logic [2:0] [127:0] bus_wdata;
    logic [127:0] mem_wdata;
    logic [2:0] [15:0] bus_wstrb;
    logic [15:0] mem_wstrb;
    logic [2:0]  bus_wlast;
    logic  mem_wlast;
    logic [2:0]  bus_wvalid;
    logic  mem_wvalid;
    logic [2:0]  bus_wready;
    logic  mem_wready;
    logic [2:0] [1:0] bus_bresp;
    logic [1:0] mem_bresp;
    logic [2:0] [5:0] bus_bid;
    logic [5:0] mem_bid;
    logic [2:0]  bus_bvalid;
    logic  mem_bvalid;
    logic [2:0]  bus_bready;
    logic  mem_bready;
    assign mem_araddr=bus_araddr[owner];
    assign mem_arlen=bus_arlen[owner];
    assign mem_arsize=bus_arsize[owner];
    assign mem_arburst=bus_arburst[owner];
    assign mem_arid=bus_arid[owner];
    assign mem_arcache=bus_arcache[owner];
    assign mem_arprot=bus_arprot[owner];
    assign mem_arlock=bus_arlock[owner];
    assign mem_arqos=bus_arqos[owner];
    assign mem_arvalid=bus_arvalid[owner];
    assign bus_arready[0]=owner==0 ? mem_arready : '0;
    assign bus_arready[1]=owner==1 ? mem_arready : '0;
    assign bus_arready[2]=owner==2 ? mem_arready : '0;
    assign bus_rdata[0]=owner==0 ? mem_rdata : '0;
    assign bus_rdata[1]=owner==1 ? mem_rdata : '0;
    assign bus_rdata[2]=owner==2 ? mem_rdata : '0;
    assign bus_rresp[0]=owner==0 ? mem_rresp : '0;
    assign bus_rresp[1]=owner==1 ? mem_rresp : '0;
    assign bus_rresp[2]=owner==2 ? mem_rresp : '0;
    assign bus_rid[0]=owner==0 ? mem_rid : '0;
    assign bus_rid[1]=owner==1 ? mem_rid : '0;
    assign bus_rid[2]=owner==2 ? mem_rid : '0;
    assign bus_rlast[0]=owner==0 ? mem_rlast : '0;
    assign bus_rlast[1]=owner==1 ? mem_rlast : '0;
    assign bus_rlast[2]=owner==2 ? mem_rlast : '0;
    assign bus_rvalid[0]=owner==0 ? mem_rvalid : '0;
    assign bus_rvalid[1]=owner==1 ? mem_rvalid : '0;
    assign bus_rvalid[2]=owner==2 ? mem_rvalid : '0;
    assign mem_rready=bus_rready[owner];
    assign mem_awaddr=bus_awaddr[owner];
    assign mem_awlen=bus_awlen[owner];
    assign mem_awsize=bus_awsize[owner];
    assign mem_awburst=bus_awburst[owner];
    assign mem_awid=bus_awid[owner];
    assign mem_awcache=bus_awcache[owner];
    assign mem_awprot=bus_awprot[owner];
    assign mem_awlock=bus_awlock[owner];
    assign mem_awqos=bus_awqos[owner];
    assign mem_awvalid=bus_awvalid[owner];
    assign bus_awready[0]=owner==0 ? mem_awready : '0;
    assign bus_awready[1]=owner==1 ? mem_awready : '0;
    assign bus_awready[2]=owner==2 ? mem_awready : '0;
    assign mem_wdata=bus_wdata[owner];
    assign mem_wstrb=bus_wstrb[owner];
    assign mem_wlast=bus_wlast[owner];
    assign mem_wvalid=bus_wvalid[owner];
    assign bus_wready[0]=owner==0 ? mem_wready : '0;
    assign bus_wready[1]=owner==1 ? mem_wready : '0;
    assign bus_wready[2]=owner==2 ? mem_wready : '0;
    assign bus_bresp[0]=owner==0 ? mem_bresp : '0;
    assign bus_bresp[1]=owner==1 ? mem_bresp : '0;
    assign bus_bresp[2]=owner==2 ? mem_bresp : '0;
    assign bus_bid[0]=owner==0 ? mem_bid : '0;
    assign bus_bid[1]=owner==1 ? mem_bid : '0;
    assign bus_bid[2]=owner==2 ? mem_bid : '0;
    assign bus_bvalid[0]=owner==0 ? mem_bvalid : '0;
    assign bus_bvalid[1]=owner==1 ? mem_bvalid : '0;
    assign bus_bvalid[2]=owner==2 ? mem_bvalid : '0;
    assign mem_bready=bus_bready[owner];
    vector_dma vector_engine (
        .clk(clk),.resetn(resetn),.cmd_valid(vec_cmd_valid && ticks%5!=0),.cmd_ready(vec_ready_internal),
        .cmd_op(vec_op),.cmd_length(vec_length),.cmd_position(vec_position),.cmd_epsilon(vec_epsilon),
        .cmd_a_addr(vec_a_addr),.cmd_b_addr(vec_b_addr),.cmd_y_addr(vec_y_addr),
        .ack(vec_ack),.busy(vec_busy),.done(vec_done),.errors(vec_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),.inverse(),
        .m_axi_araddr(bus_araddr[0]),
        .m_axi_arlen(bus_arlen[0]),
        .m_axi_arsize(bus_arsize[0]),
        .m_axi_arburst(bus_arburst[0]),
        .m_axi_arid(bus_arid[0]),
        .m_axi_arcache(bus_arcache[0]),
        .m_axi_arprot(bus_arprot[0]),
        .m_axi_arlock(bus_arlock[0]),
        .m_axi_arqos(bus_arqos[0]),
        .m_axi_arvalid(bus_arvalid[0]),
        .m_axi_arready(bus_arready[0]),
        .m_axi_rdata(bus_rdata[0]),
        .m_axi_rresp(bus_rresp[0]),
        .m_axi_rid(bus_rid[0]),
        .m_axi_rlast(bus_rlast[0]),
        .m_axi_rvalid(bus_rvalid[0]),
        .m_axi_rready(bus_rready[0]),
        .m_axi_awaddr(bus_awaddr[0]),
        .m_axi_awlen(bus_awlen[0]),
        .m_axi_awsize(bus_awsize[0]),
        .m_axi_awburst(bus_awburst[0]),
        .m_axi_awid(bus_awid[0]),
        .m_axi_awcache(bus_awcache[0]),
        .m_axi_awprot(bus_awprot[0]),
        .m_axi_awlock(bus_awlock[0]),
        .m_axi_awqos(bus_awqos[0]),
        .m_axi_awvalid(bus_awvalid[0]),
        .m_axi_awready(bus_awready[0]),
        .m_axi_wdata(bus_wdata[0]),
        .m_axi_wstrb(bus_wstrb[0]),
        .m_axi_wlast(bus_wlast[0]),
        .m_axi_wvalid(bus_wvalid[0]),
        .m_axi_wready(bus_wready[0]),
        .m_axi_bresp(bus_bresp[0]),
        .m_axi_bid(bus_bid[0]),
        .m_axi_bvalid(bus_bvalid[0]),
        .m_axi_bready(bus_bready[0])
    );
    matvec_dma #(.RADIX3(1)) matvec_engine (
            .external_data(128'd0),.external_valid(1'b0),.external_last(1'b0),.external_shift(9'sd0),.external_errors(3'd0),.external_ready(),
        .clk(clk),.resetn(resetn),.cmd_valid(mv_cmd_valid && ticks%7!=0),.cmd_ready(mv_ready_internal),
        .cmd_activation_addr(mv_activation_addr),.cmd_weight_addr(mv_weight_addr),.cmd_result_addr(mv_result_addr),
        .cmd_cols(mv_cols),.cmd_rows(mv_rows),.cmd_int16(mv_int16),.cmd_bf16_input(mv_bf16_input),
        .cmd_bf16_output(mv_bf16_output),.cmd_shift(mv_shift),.cmd_weight_scale(mv_weight_scale),
        .cmd_scale_from_ddr(mv_scale_from_ddr),.cmd_scale_addr(mv_scale_addr),
        .ack(mv_ack),.busy(mv_busy),.done(mv_done),.errors(mv_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),.compute_stalls(),
        .m_axi_araddr(bus_araddr[1]),
        .m_axi_arlen(bus_arlen[1]),
        .m_axi_arsize(bus_arsize[1]),
        .m_axi_arburst(bus_arburst[1]),
        .m_axi_arid(bus_arid[1]),
        .m_axi_arcache(bus_arcache[1]),
        .m_axi_arprot(bus_arprot[1]),
        .m_axi_arlock(bus_arlock[1]),
        .m_axi_arqos(bus_arqos[1]),
        .m_axi_arvalid(bus_arvalid[1]),
        .m_axi_arready(bus_arready[1]),
        .m_axi_rdata(bus_rdata[1]),
        .m_axi_rresp(bus_rresp[1]),
        .m_axi_rid(bus_rid[1]),
        .m_axi_rlast(bus_rlast[1]),
        .m_axi_rvalid(bus_rvalid[1]),
        .m_axi_rready(bus_rready[1]),
        .m_axi_awaddr(bus_awaddr[1]),
        .m_axi_awlen(bus_awlen[1]),
        .m_axi_awsize(bus_awsize[1]),
        .m_axi_awburst(bus_awburst[1]),
        .m_axi_awid(bus_awid[1]),
        .m_axi_awcache(bus_awcache[1]),
        .m_axi_awprot(bus_awprot[1]),
        .m_axi_awlock(bus_awlock[1]),
        .m_axi_awqos(bus_awqos[1]),
        .m_axi_awvalid(bus_awvalid[1]),
        .m_axi_awready(bus_awready[1]),
        .m_axi_wdata(bus_wdata[1]),
        .m_axi_wstrb(bus_wstrb[1]),
        .m_axi_wlast(bus_wlast[1]),
        .m_axi_wvalid(bus_wvalid[1]),
        .m_axi_wready(bus_wready[1]),
        .m_axi_bresp(bus_bresp[1]),
        .m_axi_bid(bus_bid[1]),
        .m_axi_bvalid(bus_bvalid[1]),
        .m_axi_bready(bus_bready[1])
    );
    if(GROUP_HEADS==1) begin: single
    attention_dma attention_engine (
        .clk(clk),.resetn(resetn),.cmd_valid(attn_cmd_valid && ticks%11!=0),.cmd_ready(attn_ready_internal),
        .cmd_q_addr(attn_q_addr),.cmd_k_addr(attn_k_addr),.cmd_v_addr(attn_v_addr),.cmd_y_addr(attn_y_addr),
        .cmd_tokens(attn_tokens),.cmd_position(attn_position),
        .ack(attn_ack),.busy(attn_busy),.done(attn_done),.errors(attn_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),
        .m_axi_araddr(bus_araddr[2]),
        .m_axi_arlen(bus_arlen[2]),
        .m_axi_arsize(bus_arsize[2]),
        .m_axi_arburst(bus_arburst[2]),
        .m_axi_arid(bus_arid[2]),
        .m_axi_arcache(bus_arcache[2]),
        .m_axi_arprot(bus_arprot[2]),
        .m_axi_arlock(bus_arlock[2]),
        .m_axi_arqos(bus_arqos[2]),
        .m_axi_arvalid(bus_arvalid[2]),
        .m_axi_arready(bus_arready[2]),
        .m_axi_rdata(bus_rdata[2]),
        .m_axi_rresp(bus_rresp[2]),
        .m_axi_rid(bus_rid[2]),
        .m_axi_rlast(bus_rlast[2]),
        .m_axi_rvalid(bus_rvalid[2]),
        .m_axi_rready(bus_rready[2]),
        .m_axi_awaddr(bus_awaddr[2]),
        .m_axi_awlen(bus_awlen[2]),
        .m_axi_awsize(bus_awsize[2]),
        .m_axi_awburst(bus_awburst[2]),
        .m_axi_awid(bus_awid[2]),
        .m_axi_awcache(bus_awcache[2]),
        .m_axi_awprot(bus_awprot[2]),
        .m_axi_awlock(bus_awlock[2]),
        .m_axi_awqos(bus_awqos[2]),
        .m_axi_awvalid(bus_awvalid[2]),
        .m_axi_awready(bus_awready[2]),
        .m_axi_wdata(bus_wdata[2]),
        .m_axi_wstrb(bus_wstrb[2]),
        .m_axi_wlast(bus_wlast[2]),
        .m_axi_wvalid(bus_wvalid[2]),
        .m_axi_wready(bus_wready[2]),
        .m_axi_bresp(bus_bresp[2]),
        .m_axi_bid(bus_bid[2]),
        .m_axi_bvalid(bus_bvalid[2]),
        .m_axi_bready(bus_bready[2])
    );
    end else begin: grouped
    attention_group_dma #(.HEADS(GROUP_HEADS)) attention_engine (
        .cmd_single(1'b0),.clk(clk),.resetn(resetn),.cmd_valid(attn_cmd_valid && ticks%11!=0),.cmd_ready(attn_ready_internal),
        .cmd_q_addr(attn_q_addr),.cmd_k_addr(attn_k_addr),.cmd_v_addr(attn_v_addr),.cmd_y_addr(attn_y_addr),
        .cmd_tokens(attn_tokens),.cmd_position(attn_position),
        .ack(attn_ack),.busy(attn_busy),.done(attn_done),.errors(attn_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),
        .m_axi_araddr(bus_araddr[2]),
        .m_axi_arlen(bus_arlen[2]),
        .m_axi_arsize(bus_arsize[2]),
        .m_axi_arburst(bus_arburst[2]),
        .m_axi_arid(bus_arid[2]),
        .m_axi_arcache(bus_arcache[2]),
        .m_axi_arprot(bus_arprot[2]),
        .m_axi_arlock(bus_arlock[2]),
        .m_axi_arqos(bus_arqos[2]),
        .m_axi_arvalid(bus_arvalid[2]),
        .m_axi_arready(bus_arready[2]),
        .m_axi_rdata(bus_rdata[2]),
        .m_axi_rresp(bus_rresp[2]),
        .m_axi_rid(bus_rid[2]),
        .m_axi_rlast(bus_rlast[2]),
        .m_axi_rvalid(bus_rvalid[2]),
        .m_axi_rready(bus_rready[2]),
        .m_axi_awaddr(bus_awaddr[2]),
        .m_axi_awlen(bus_awlen[2]),
        .m_axi_awsize(bus_awsize[2]),
        .m_axi_awburst(bus_awburst[2]),
        .m_axi_awid(bus_awid[2]),
        .m_axi_awcache(bus_awcache[2]),
        .m_axi_awprot(bus_awprot[2]),
        .m_axi_awlock(bus_awlock[2]),
        .m_axi_awqos(bus_awqos[2]),
        .m_axi_awvalid(bus_awvalid[2]),
        .m_axi_awready(bus_awready[2]),
        .m_axi_wdata(bus_wdata[2]),
        .m_axi_wstrb(bus_wstrb[2]),
        .m_axi_wlast(bus_wlast[2]),
        .m_axi_wvalid(bus_wvalid[2]),
        .m_axi_wready(bus_wready[2]),
        .m_axi_bresp(bus_bresp[2]),
        .m_axi_bid(bus_bid[2]),
        .m_axi_bvalid(bus_bvalid[2]),
        .m_axi_bready(bus_bready[2])
    );
    end
    axi_test_memory #(.ADDRESS_BITS(22)) memory (
        .clk(clk),.resetn(resetn),.fault(memory_fault),
        .araddr(mem_araddr),
        .arlen(mem_arlen),
        .arsize(mem_arsize),
        .arburst(mem_arburst),
        .arid(mem_arid),
        .arcache(mem_arcache),
        .arprot(mem_arprot),
        .arlock(mem_arlock),
        .arqos(mem_arqos),
        .arvalid(mem_arvalid),
        .arready(mem_arready),
        .rdata(mem_rdata),
        .rresp(mem_rresp),
        .rid(mem_rid),
        .rlast(mem_rlast),
        .rvalid(mem_rvalid),
        .rready(mem_rready),
        .awaddr(mem_awaddr),
        .awlen(mem_awlen),
        .awsize(mem_awsize),
        .awburst(mem_awburst),
        .awid(mem_awid),
        .awcache(mem_awcache),
        .awprot(mem_awprot),
        .awlock(mem_awlock),
        .awqos(mem_awqos),
        .awvalid(mem_awvalid),
        .awready(mem_awready),
        .wdata(mem_wdata),
        .wstrb(mem_wstrb),
        .wlast(mem_wlast),
        .wvalid(mem_wvalid),
        .wready(mem_wready),
        .bresp(mem_bresp),
        .bid(mem_bid),
        .bvalid(mem_bvalid),
        .bready(mem_bready)
    );

    localparam integer MASK=(1<<22)-1,LAYER_BEATS=13987840/16;
    localparam logic [39:0] MODEL=40'h827241000;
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
            if(previous_owner!=owner && (memory.rc || memory.wc || memory.bc || mem_rvalid || mem_bvalid))
                $fatal(1,"Memory ownership changed with outstanding traffic");
            if(mem_rvalid && mem_rready) reads++;
            if(mem_wvalid && mem_wready) writes++;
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
    task automatic start(input integer clear,l,p);
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"Layer not idle");
        cmd_clear=clear; cmd_layer=l; cmd_position=p; cmd_x_addr=X;
        current_y=token%2 ? X : Y; cmd_y_addr=current_y; cmd_workspace_addr=W;
        local_stages=0; before_reads=reads; before_writes=writes; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        cmd_clear=1; cmd_layer=63; cmd_position=8191;
        cmd_x_addr='1; cmd_y_addr='1; cmd_workspace_addr='1;
    endtask
    task automatic finish(input integer error,stages);
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[5:0] || completed_stages!=stages || local_stages!=stages ||
           vec_busy || mv_busy || attn_busy || vec_done || mv_done || attn_done ||
           memory.rc || memory.wc || memory.bc || mem_rvalid || mem_bvalid)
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
        ack=1; @(negedge clk); #1; ack=0;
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
        prepare_buffers(); reset_all(); clear_all();
        for(integer p=0;p<5;p++) begin
            token=p; prepare_buffers(); start(0,0,p); finish(0,18);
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
        $display("PASS: %0d layer commands, real resident weights/scales, full intermediate comparisons, cache, aliases and AXI faults",commands);
        $finish;
    end
endmodule
