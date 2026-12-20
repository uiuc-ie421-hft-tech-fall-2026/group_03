`timescale 1ns / 1ps
module multihead_attention_dma_tb #(parameter integer GROUP_HEADS=1);
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_clear=0,ack=0,busy,done,faulted;
    logic [5:0] cmd_layer=0;
    logic [12:0] cmd_position=0;
    logic [39:0] cmd_q_addr,cmd_k_addr,cmd_v_addr,cmd_y_addr;
    logic [3:0] errors,completed_copies;
    logic [2:0] cache_errors;
    logic [6:0] copy_errors;
    logic [5:0] attention_errors,completed_heads;
    logic [31:0] cycles;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done=0;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    logic [6:0] copy_result_errors=0;
    logic attn_cmd_valid,attn_cmd_ready,attn_ack,attn_done=0;
    logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr;
    logic [12:0] attn_tokens,attn_position;
    logic [5:0] attn_result_errors=0;

    multihead_attention_controller #(.GROUP_HEADS(GROUP_HEADS)) dut(.*);
    logic copy_ready_internal,attn_ready_internal,copy_busy,attn_busy;
    wire use_attention=attn_busy || attn_cmd_valid;
    integer ticks=0,commands=0,reads=0,writes=0,before_reads,before_writes,copy_jobs=0,attn_jobs=0;
    integer fault_target=0,fault_kind=0,fault_after=0;
    logic [1:0] memory_fault;
    logic previous_owner=0;
    assign copy_cmd_ready=copy_ready_internal && ticks%5!=0;
    assign attn_cmd_ready=attn_ready_internal && ticks%7!=0;
    assign memory_fault=((fault_target==1 && !use_attention && copy_jobs-1==fault_after) ||
                         (fault_target==2 && use_attention && attn_jobs-1==fault_after)) ? fault_kind[1:0] : 0;
    logic [1:0] [39:0] bus_araddr;
    logic [39:0] mem_araddr;
    logic [1:0] [7:0] bus_arlen;
    logic [7:0] mem_arlen;
    logic [1:0] [2:0] bus_arsize;
    logic [2:0] mem_arsize;
    logic [1:0] [1:0] bus_arburst;
    logic [1:0] mem_arburst;
    logic [1:0] [5:0] bus_arid;
    logic [5:0] mem_arid;
    logic [1:0] [3:0] bus_arcache;
    logic [3:0] mem_arcache;
    logic [1:0] [2:0] bus_arprot;
    logic [2:0] mem_arprot;
    logic [1:0]  bus_arlock;
    logic  mem_arlock;
    logic [1:0] [3:0] bus_arqos;
    logic [3:0] mem_arqos;
    logic [1:0]  bus_arvalid;
    logic  mem_arvalid;
    logic [1:0]  bus_arready;
    logic  mem_arready;
    logic [1:0] [127:0] bus_rdata;
    logic [127:0] mem_rdata;
    logic [1:0] [1:0] bus_rresp;
    logic [1:0] mem_rresp;
    logic [1:0] [5:0] bus_rid;
    logic [5:0] mem_rid;
    logic [1:0]  bus_rlast;
    logic  mem_rlast;
    logic [1:0]  bus_rvalid;
    logic  mem_rvalid;
    logic [1:0]  bus_rready;
    logic  mem_rready;
    logic [1:0] [39:0] bus_awaddr;
    logic [39:0] mem_awaddr;
    logic [1:0] [7:0] bus_awlen;
    logic [7:0] mem_awlen;
    logic [1:0] [2:0] bus_awsize;
    logic [2:0] mem_awsize;
    logic [1:0] [1:0] bus_awburst;
    logic [1:0] mem_awburst;
    logic [1:0] [5:0] bus_awid;
    logic [5:0] mem_awid;
    logic [1:0] [3:0] bus_awcache;
    logic [3:0] mem_awcache;
    logic [1:0] [2:0] bus_awprot;
    logic [2:0] mem_awprot;
    logic [1:0]  bus_awlock;
    logic  mem_awlock;
    logic [1:0] [3:0] bus_awqos;
    logic [3:0] mem_awqos;
    logic [1:0]  bus_awvalid;
    logic  mem_awvalid;
    logic [1:0]  bus_awready;
    logic  mem_awready;
    logic [1:0] [127:0] bus_wdata;
    logic [127:0] mem_wdata;
    logic [1:0] [15:0] bus_wstrb;
    logic [15:0] mem_wstrb;
    logic [1:0]  bus_wlast;
    logic  mem_wlast;
    logic [1:0]  bus_wvalid;
    logic  mem_wvalid;
    logic [1:0]  bus_wready;
    logic  mem_wready;
    logic [1:0] [1:0] bus_bresp;
    logic [1:0] mem_bresp;
    logic [1:0] [5:0] bus_bid;
    logic [5:0] mem_bid;
    logic [1:0]  bus_bvalid;
    logic  mem_bvalid;
    logic [1:0]  bus_bready;
    logic  mem_bready;
    assign mem_araddr=bus_araddr[use_attention];
    assign mem_arlen=bus_arlen[use_attention];
    assign mem_arsize=bus_arsize[use_attention];
    assign mem_arburst=bus_arburst[use_attention];
    assign mem_arid=bus_arid[use_attention];
    assign mem_arcache=bus_arcache[use_attention];
    assign mem_arprot=bus_arprot[use_attention];
    assign mem_arlock=bus_arlock[use_attention];
    assign mem_arqos=bus_arqos[use_attention];
    assign mem_arvalid=bus_arvalid[use_attention];
    assign bus_arready[0]=use_attention ? '0 : mem_arready;
    assign bus_arready[1]=use_attention ? mem_arready : '0;
    assign bus_rdata[0]=use_attention ? '0 : mem_rdata;
    assign bus_rdata[1]=use_attention ? mem_rdata : '0;
    assign bus_rresp[0]=use_attention ? '0 : mem_rresp;
    assign bus_rresp[1]=use_attention ? mem_rresp : '0;
    assign bus_rid[0]=use_attention ? '0 : mem_rid;
    assign bus_rid[1]=use_attention ? mem_rid : '0;
    assign bus_rlast[0]=use_attention ? '0 : mem_rlast;
    assign bus_rlast[1]=use_attention ? mem_rlast : '0;
    assign bus_rvalid[0]=use_attention ? '0 : mem_rvalid;
    assign bus_rvalid[1]=use_attention ? mem_rvalid : '0;
    assign mem_rready=bus_rready[use_attention];
    assign mem_awaddr=bus_awaddr[use_attention];
    assign mem_awlen=bus_awlen[use_attention];
    assign mem_awsize=bus_awsize[use_attention];
    assign mem_awburst=bus_awburst[use_attention];
    assign mem_awid=bus_awid[use_attention];
    assign mem_awcache=bus_awcache[use_attention];
    assign mem_awprot=bus_awprot[use_attention];
    assign mem_awlock=bus_awlock[use_attention];
    assign mem_awqos=bus_awqos[use_attention];
    assign mem_awvalid=bus_awvalid[use_attention];
    assign bus_awready[0]=use_attention ? '0 : mem_awready;
    assign bus_awready[1]=use_attention ? mem_awready : '0;
    assign mem_wdata=bus_wdata[use_attention];
    assign mem_wstrb=bus_wstrb[use_attention];
    assign mem_wlast=bus_wlast[use_attention];
    assign mem_wvalid=bus_wvalid[use_attention];
    assign bus_wready[0]=use_attention ? '0 : mem_wready;
    assign bus_wready[1]=use_attention ? mem_wready : '0;
    assign bus_bresp[0]=use_attention ? '0 : mem_bresp;
    assign bus_bresp[1]=use_attention ? mem_bresp : '0;
    assign bus_bid[0]=use_attention ? '0 : mem_bid;
    assign bus_bid[1]=use_attention ? mem_bid : '0;
    assign bus_bvalid[0]=use_attention ? '0 : mem_bvalid;
    assign bus_bvalid[1]=use_attention ? mem_bvalid : '0;
    assign mem_bready=bus_bready[use_attention];
    vector_dma copy_engine(
        .clk(clk),.resetn(resetn),.cmd_valid(copy_cmd_valid && ticks%5!=0),.cmd_ready(copy_ready_internal),
        .cmd_op(3'd0),.cmd_length(copy_length),.cmd_position(16'd0),.cmd_epsilon(32'd0),
        .cmd_a_addr(copy_src_addr),.cmd_b_addr(40'd0),.cmd_y_addr(copy_dst_addr),
        .ack(copy_ack),.busy(copy_busy),.done(copy_done),.errors(copy_result_errors),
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
    if(GROUP_HEADS==1) begin: single
    attention_dma attention(
        .clk(clk),.resetn(resetn),.cmd_valid(attn_cmd_valid && ticks%7!=0),.cmd_ready(attn_ready_internal),
        .cmd_tokens(attn_tokens),.cmd_position(attn_position),
        .cmd_q_addr(attn_q_addr),.cmd_k_addr(attn_k_addr),.cmd_v_addr(attn_v_addr),.cmd_y_addr(attn_y_addr),
        .ack(attn_ack),.busy(attn_busy),.done(attn_done),.errors(attn_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),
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
    end else begin: grouped
    attention_group_dma #(.HEADS(GROUP_HEADS)) attention(
        .cmd_single(1'b0),.clk(clk),.resetn(resetn),.cmd_valid(attn_cmd_valid && ticks%7!=0),.cmd_ready(attn_ready_internal),
        .cmd_tokens(attn_tokens),.cmd_position(attn_position),
        .cmd_q_addr(attn_q_addr),.cmd_k_addr(attn_k_addr),.cmd_v_addr(attn_v_addr),.cmd_y_addr(attn_y_addr),
        .ack(attn_ack),.busy(attn_busy),.done(attn_done),.errors(attn_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),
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
    end
    // Only one engine owns memory at a time; assert the queues drain before switching.
    axi_test_memory #(.ADDRESS_BITS(20)) mem(.clk(clk),.resetn(resetn),.fault(memory_fault),.araddr(mem_araddr),.arlen(mem_arlen),.arsize(mem_arsize),.arburst(mem_arburst),.arid(mem_arid),.arcache(mem_arcache),.arprot(mem_arprot),.arlock(mem_arlock),.arqos(mem_arqos),.arvalid(mem_arvalid),.arready(mem_arready),.rdata(mem_rdata),.rresp(mem_rresp),.rid(mem_rid),.rlast(mem_rlast),.rvalid(mem_rvalid),.rready(mem_rready),.awaddr(mem_awaddr),.awlen(mem_awlen),.awsize(mem_awsize),.awburst(mem_awburst),.awid(mem_awid),.awcache(mem_awcache),.awprot(mem_awprot),.awlock(mem_awlock),.awqos(mem_awqos),.awvalid(mem_awvalid),.awready(mem_awready),.wdata(mem_wdata),.wstrb(mem_wstrb),.wlast(mem_wlast),.wvalid(mem_wvalid),.wready(mem_wready),.bresp(mem_bresp),.bid(mem_bid),.bvalid(mem_bvalid),.bready(mem_bready));
    localparam integer MASK=(1<<20)-1;
    localparam logic [39:0] CACHE=40'h840275000,SCRATCH=40'h852e75000;
    localparam logic [39:0] Q=SCRATCH+40'h60ff0,K=SCRATCH+40'h80ff0,V=SCRATCH+40'ha0ff0,Y=SCRATCH+40'hc0ff0;
    localparam logic [127:0] CANARY=128'h1234a55a1234a55a1234a55a1234a55a;
    logic [127:0] queries[0:1599],keys[0:399],values[0:399],outputs[0:1599];
    logic [39:0] destination;
    integer position,verified_vectors=0;
    always @(posedge clk) begin
        ticks++;
        if(ticks>5000000) $fatal(1,"Multihead DMA timeout");
        if(!resetn) previous_owner<=0;
        else begin
            if(use_attention!=previous_owner && (mem.rc || mem.wc || mem.bc))
                $fatal(1,"Changed memory owner with outstanding traffic");
            previous_owner<=use_attention;
            if(copy_busy && attn_busy) $fatal(1,"Overlapping engine ownership");
            if(mem_rvalid && mem_rready) reads++;
            if(mem_wvalid && mem_wready) writes++;
            if(copy_cmd_valid && copy_cmd_ready) copy_jobs++;
            if(attn_cmd_valid && attn_cmd_ready) attn_jobs++;
        end
    end
    function automatic logic [39:0] row(input integer l,kind,h,p);
        row=CACHE+(((l*2+kind)*5+h)*4096+p)*256;
    endfunction
    task automatic reset_all;
        @(negedge clk); resetn=0; cmd_valid=0; ack=0; fault_target=0;
        repeat(4) @(negedge clk); #1; resetn=1;
        @(negedge clk); #1;
        if(busy || done || faulted || !cmd_ready) $fatal(1,"Bad reset");
    endtask
    task automatic seed(input integer p,input logic [39:0] y);
        for(integer b=0;b<320;b++) mem.memory[((Q+b*16)>>4)&MASK]=queries[p*320+b];
        for(integer b=0;b<80;b++) begin
            mem.memory[((K+b*16)>>4)&MASK]=keys[p*80+b];
            mem.memory[((V+b*16)>>4)&MASK]=values[p*80+b];
        end
        mem.memory[((y-16)>>4)&MASK]=CANARY;
        mem.memory[((y+5120)>>4)&MASK]=CANARY;
        if(y!=Q && y!=K && y!=V)
            for(integer b=0;b<320;b++) mem.memory[((y+b*16)>>4)&MASK]='1;
    endtask
    task automatic check_result(input integer l,p,input logic [39:0] y);
        logic [127:0] actual,expected;
        for(integer b=0;b<320;b++) begin
            actual=mem.memory[((y+b*16)>>4)&MASK]; expected=outputs[p*320+b];
            if(actual!==expected) $fatal(1,"Multihead output mismatch token=%0d beat=%0d got=%h expected=%h",p,b,actual,expected);
        end
        for(integer kind=0;kind<2;kind++)
            for(integer h=0;h<5;h++)
                for(integer t=0;t<=p;t++)
                    for(integer b=0;b<16;b++) begin
                        actual=mem.memory[((row(l,kind,h,t)+b*16)>>4)&MASK];
                        expected=kind ? values[t*80+h*16+b] : keys[t*80+h*16+b];
                        if(actual!==expected) $fatal(1,"Cached prefix differs after attention");
                    end
        if(mem.memory[((y-16)>>4)&MASK]!==CANARY || mem.memory[((y+5120)>>4)&MASK]!==CANARY)
            $fatal(1,"Attention output canary damaged");
    endtask
    task automatic start(input integer clear,l,p,input logic [39:0] y);
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Multihead not ready");
        cmd_clear=clear; cmd_layer=l; cmd_position=p;
        cmd_q_addr=Q; cmd_k_addr=K; cmd_v_addr=V; cmd_y_addr=y;
        position=p; destination=y; before_reads=reads; before_writes=writes; copy_jobs=0; attn_jobs=0;
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        cmd_clear=1; cmd_layer=63; cmd_position=8191;
        cmd_q_addr='1; cmd_k_addr='1; cmd_v_addr='1; cmd_y_addr='1;
    endtask
    task automatic finish(input integer error,copies,heads,cache_error,copy_error,attn_error);
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[3:0] || completed_copies!=copies || completed_heads!=heads ||
           copy_jobs!=copies || attn_jobs*GROUP_HEADS!=heads || cache_errors!==cache_error[2:0] ||
           copy_errors!==copy_error[6:0] || attention_errors!==attn_error[5:0] ||
           reads-before_reads!=copies*16+heads*16+(heads/GROUP_HEADS)*32*(position+1) ||
           writes-before_writes!=(copies+heads)*16 ||
           mem.rc || mem.wc || mem.bc || copy_done || attn_done || copy_busy || attn_busy)
            $fatal(1,"Multihead DMA status/count/drain mismatch e=%h c=%0d h=%0d ce=%h ae=%h read=%0d write=%0d",
                   errors,completed_copies,completed_heads,copy_errors,attention_errors,reads-before_reads,writes-before_writes);
        commands++;
        if(commands%2==0) begin
            repeat(3) @(negedge clk);
            if(!done || errors!==error[3:0]) $fatal(1,"Completion did not hold");
            ack=1; @(negedge clk); #1; ack=0;
            if(done || errors || cache_errors || copy_errors || attention_errors) $fatal(1,"ACK failed");
        end
    endtask
    task automatic clear_all;
        start(1,63,8191,0); finish(0,0,0,0,0,0);
        if(faulted) $fatal(1,"Clear failed");
    endtask
    task automatic normal(input integer l,p,input logic [39:0] y);
        seed(p,y); start(0,l,p,y); finish(0,10,20,0,0,0); check_result(l,p,y);
        if(faulted) $fatal(1,"Successful command faulted");
        verified_vectors++;
    endtask
    initial begin
        $readmemh("q.hex",queries); $readmemh("k.hex",keys);
        $readmemh("v.hex",values); $readmemh("y.hex",outputs);
        // Memory aliases 16 MiB; reset validity between the separate layer tests.
        for(integer scenario=0;scenario<4;scenario++) begin
            reset_all();
            for(integer p=0;p<5;p++)
                normal(scenario==1 ? 29 : 0,p,scenario==0 ? Y : scenario==1 ? Q : scenario==2 ? K : V);
            start(0,scenario==1 ? 29 : 0,4,Y); finish(2,0,0,2,0,0);
            clear_all(); start(0,0,1,Y); finish(2,0,0,2,0,0);
        end
        for(integer kind=1;kind<=3;kind++) begin
            reset_all(); seed(0,Y); fault_target=1; fault_kind=kind; fault_after=9;
            start(0,0,0,Y); finish(2,10,0,4,kind==2 ? 64 : 32,0);
            if(faulted) $fatal(1,"Copy failure prevented retry");
            fault_target=0; normal(0,0,Y);
            seed(1,Q); fault_target=2; fault_after=kind==1 ? 0 : kind==2 ? (10/GROUP_HEADS)-1 : (20/GROUP_HEADS)-1;
            start(0,0,1,Q); finish(4,10,(fault_after+1)*GROUP_HEADS,0,0,kind==2 ? 32 : 16);
            if(!faulted) $fatal(1,"Attention failure did not poison context");
            start(0,0,1,Y); finish(8,0,0,0,0,0);
            fault_target=0; clear_all(); normal(0,0,Y);
        end
        reset_all(); seed(0,Y);
        mem.memory[(V>>4)&MASK][15:0]=16'h7fc1;
        start(0,0,0,Y); finish(2,6,0,4,16,0); normal(0,0,Y);
        clear_all(); seed(0,Y); mem.memory[(Q>>4)&MASK][15:0]=16'h7fc1;
        start(0,0,0,Y); finish(4,10,GROUP_HEADS,0,0,8);
        start(0,0,0,Y); finish(8,0,0,0,0,0); clear_all(); normal(0,0,Y);
        clear_all(); seed(0,Y); start(0,0,0,Y);
        wait(copy_busy && mem_wvalid && mem_wready); reset_all(); normal(0,0,Y);
        seed(1,Q); start(0,0,1,Q);
        wait(attn_jobs==5 && attn_busy && mem_wvalid && mem_wready); reset_all();
        start(0,0,1,Y); finish(2,0,0,2,0,0); normal(0,0,Y);
        $display("PASS: %0d multihead commands through real cache/copy/attention DMA, checkpoint outputs, prefixes, faults and reset",commands);
        $display("VERIFIED: %0d full vectors / %0d BF16 output elements",verified_vectors,verified_vectors*2560);
        $finish;
    end
endmodule
