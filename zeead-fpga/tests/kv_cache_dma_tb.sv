`timescale 1ns / 1ps
module kv_cache_dma_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [1:0] cmd_op=0;
    logic [5:0] cmd_layer=0,cmd_q_head=0;
    logic [12:0] cmd_position=0;
    logic [39:0] cmd_k_addr,cmd_v_addr;
    logic [2:0] errors;
    logic [6:0] copy_errors;
    logic [3:0] completed_copies;
    logic [31:0] cycles;
    logic lookup_valid;
    logic [39:0] lookup_k_addr,lookup_v_addr;
    logic [12:0] lookup_tokens;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    logic [6:0] copy_result_errors;
    logic [39:0] m_axi_araddr;
    logic [7:0] m_axi_arlen;
    logic [2:0] m_axi_arsize;
    logic [1:0] m_axi_arburst;
    logic [5:0] m_axi_arid;
    logic [3:0] m_axi_arcache;
    logic [2:0] m_axi_arprot;
    logic m_axi_arlock;
    logic [3:0] m_axi_arqos;
    logic m_axi_arvalid, m_axi_arready;
    logic [127:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    logic [5:0] m_axi_rid;
    logic m_axi_rlast, m_axi_rvalid, m_axi_rready;
    logic [39:0] m_axi_awaddr;
    logic [7:0] m_axi_awlen;
    logic [2:0] m_axi_awsize;
    logic [1:0] m_axi_awburst;
    logic [5:0] m_axi_awid;
    logic [3:0] m_axi_awcache;
    logic [2:0] m_axi_awprot;
    logic m_axi_awlock;
    logic [3:0] m_axi_awqos;
    logic m_axi_awvalid, m_axi_awready;
    logic [127:0] m_axi_wdata;
    logic [15:0] m_axi_wstrb;
    logic m_axi_wlast, m_axi_wvalid, m_axi_wready;
    logic [1:0] m_axi_bresp;
    logic [5:0] m_axi_bid;
    logic m_axi_bvalid, m_axi_bready;
    logic [1:0] fault;



    integer fault_at=-1,fault_kind=0;
    assign fault=completed_copies==fault_at ? fault_kind[1:0] : 2'd0;
    kv_cache_controller dut(.*);
    vector_dma copy_engine(
        .clk(clk),.resetn(resetn),.cmd_valid(copy_cmd_valid),.cmd_ready(copy_cmd_ready),
        .cmd_op(3'd0),.cmd_length(copy_length),.cmd_position(16'd0),.cmd_epsilon(32'd0),
        .cmd_a_addr(copy_src_addr),.cmd_b_addr(40'd0),.cmd_y_addr(copy_dst_addr),
        .ack(copy_ack),.busy(),.done(copy_done),.errors(copy_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),.inverse(),.*
    );
    axi_test_memory #(.ADDRESS_BITS(20)) mem(.clk(clk),.resetn(resetn),.fault(fault),.araddr(m_axi_araddr),.arlen(m_axi_arlen),.arsize(m_axi_arsize),.arburst(m_axi_arburst),.arid(m_axi_arid),.arcache(m_axi_arcache),.arprot(m_axi_arprot),.arlock(m_axi_arlock),.arqos(m_axi_arqos),.arvalid(m_axi_arvalid),.arready(m_axi_arready),.rdata(m_axi_rdata),.rresp(m_axi_rresp),.rid(m_axi_rid),.rlast(m_axi_rlast),.rvalid(m_axi_rvalid),.rready(m_axi_rready),.awaddr(m_axi_awaddr),.awlen(m_axi_awlen),.awsize(m_axi_awsize),.awburst(m_axi_awburst),.awid(m_axi_awid),.awcache(m_axi_awcache),.awprot(m_axi_awprot),.awlock(m_axi_awlock),.awqos(m_axi_awqos),.awvalid(m_axi_awvalid),.awready(m_axi_awready),.wdata(m_axi_wdata),.wstrb(m_axi_wstrb),.wlast(m_axi_wlast),.wvalid(m_axi_wvalid),.wready(m_axi_wready),.bresp(m_axi_bresp),.bid(m_axi_bid),.bvalid(m_axi_bvalid),.bready(m_axi_bready));
    localparam integer MASK=(1<<20)-1;
    localparam logic [39:0] CACHE=40'h840275000,SCRATCH=40'h852e75000;
    localparam logic [39:0] K=SCRATCH+40'h60ff0,V=SCRATCH+40'h70ff0;
    localparam logic [127:0] CANARY=128'h1234a55a1234a55a1234a55a1234a55a;
    integer ticks=0,commands=0,reads=0,writes=0,before_reads,before_writes;
    integer active_layer=0,active_position=0;
    always @(posedge clk) begin
        ticks++;
        if(ticks>2000000) $fatal(1,"Cache DMA timeout");
        if(resetn && m_axi_rvalid && m_axi_rready) reads++;
        if(resetn && m_axi_wvalid && m_axi_wready) writes++;
    end
    function automatic logic [39:0] destination(input integer l,kind,h,p);
        destination=CACHE+(((l*2+kind)*5+h)*4096+p)*256;
    endfunction
    function automatic logic [127:0] pattern(input integer l,p,kind,h,b);
        logic [127:0] result;
        begin
            for(integer e=0;e<8;e++)
                result[e*16+:16]=16'h3000+((l*71+p*47+kind*640+h*128+b*8+e)%4096);
            pattern=result;
        end
    endfunction
    task automatic seed_sources(input integer l,p);
        for(integer kind=0;kind<2;kind++)
            for(integer h=0;h<5;h++)
                for(integer b=0;b<16;b++)
                    mem.memory[(((kind ? V : K)+h*256+b*16)>>4)&MASK]=pattern(l,p,kind,h,b);
        mem.memory[((K-16)>>4)&MASK]=CANARY; mem.memory[((K+1280)>>4)&MASK]=CANARY;
        mem.memory[((V-16)>>4)&MASK]=CANARY; mem.memory[((V+1280)>>4)&MASK]=CANARY;
    endtask
    task automatic seed_guards(input integer l);
        for(integer kind=0;kind<2;kind++)
            for(integer h=0;h<5;h++)
                mem.memory[((destination(l,kind,h,0)+40'h80000)>>4)&MASK]=CANARY;
    endtask
    task automatic check_prefix(input integer l,last,expected_mismatches=0);
        logic [127:0] actual,expected;
        integer mismatches;
        mismatches=0;
        for(integer kind=0;kind<2;kind++)
            for(integer h=0;h<5;h++) begin
                for(integer p=0;p<=last;p++)
                    for(integer b=0;b<16;b++) begin
                        actual=mem.memory[((destination(l,kind,h,p)+b*16)>>4)&MASK];
                        expected=pattern(l,p,kind,h,b);
                        if(actual!==expected) mismatches++;
                    end
                if(mem.memory[((destination(l,kind,h,0)+40'h80000)>>4)&MASK]!==CANARY)
                    $fatal(1,"Cache wrote outside appended rows");
            end
        if(mismatches!=expected_mismatches)
            $fatal(1,"Cache DDR prefix differs in %0d beats; expected %0d",mismatches,expected_mismatches);
        if(mem.memory[((K-16)>>4)&MASK]!==CANARY || mem.memory[((K+1280)>>4)&MASK]!==CANARY ||
           mem.memory[((V-16)>>4)&MASK]!==CANARY || mem.memory[((V+1280)>>4)&MASK]!==CANARY)
            $fatal(1,"Source canary damaged");
    endtask
    task automatic reset_all;
        @(negedge clk); resetn=0; cmd_valid=0; ack=0; fault_at=-1;
        repeat(4) @(negedge clk); #1; resetn=1;
        @(negedge clk); #1;
        if(busy || done || !cmd_ready || lookup_valid) $fatal(1,"Bad reset");
    endtask
    task automatic start(input integer op,l,p,h);
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Cache not idle");
        cmd_op=op; cmd_layer=l; cmd_position=p; cmd_q_head=h;
        cmd_k_addr=K; cmd_v_addr=V; cmd_valid=1;
        before_reads=reads; before_writes=writes;
        @(negedge clk); #1;
        cmd_valid=0; cmd_k_addr='1; cmd_v_addr='1; cmd_layer=63; cmd_position=8191;
    endtask
    task automatic finish(input integer error,copies);
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[2:0] || completed_copies!=copies ||
           reads-before_reads!=copies*16 || writes-before_writes!=copies*16 ||
           mem.rc || mem.wc || mem.bc || copy_done)
            $fatal(1,"Cache DMA completion/error/count/drain mismatch e=%h copies=%0d read=%0d write=%0d",
                   errors,completed_copies,reads-before_reads,writes-before_writes);
        if(error==4 && copy_errors!==((fault_kind==2) ? 7'h40 : 7'h20))
            $fatal(1,"Cache did not propagate vector DMA error");
        commands++;
    endtask
    task automatic lookup(input integer l,p,h,error);
        start(1,l,p,h);
        if(error==0 && (!lookup_valid || lookup_tokens!=p+1 ||
                       lookup_k_addr!==destination(l,0,h/4,0) ||
                       lookup_v_addr!==destination(l,1,h/4,0)))
            $fatal(1,"Bad cache lookup after DDR append");
        if(error!=0 && lookup_valid) $fatal(1,"Invalid prefix was exposed");
        finish(error,0);
    endtask
    initial begin
        // The memory model aliases 16 MiB; clear between layers so each layer's
        // ten disjoint 1 MiB rows remain independently observable.
        for(integer which=0;which<3;which++) begin
            active_layer=(which==2) ? 29 : which;
            reset_all(); seed_guards(active_layer);
            lookup(active_layer,0,0,2);
            for(integer p=0;p<18;p++) begin
                seed_sources(active_layer,p);
                start(0,active_layer,p,0); finish(0,10);
                check_prefix(active_layer,p);
                for(integer h=0;h<20;h++) lookup(active_layer,p,h,0);
                lookup(active_layer,p+1,0,2);
            end
            start(0,active_layer,17,0); finish(2,0);
            start(0,active_layer,19,0); finish(2,0);
        end
        // Late read/response/framing faults must not commit the partial token.
        for(integer kind=1;kind<=3;kind++) begin
            reset_all(); seed_guards(0); seed_sources(0,0);
            start(0,0,0,0); finish(0,10); check_prefix(0,0);
            seed_sources(0,1); fault_at=9; fault_kind=kind;
            start(0,0,1,0); finish(4,10);
            check_prefix(0,0); lookup(0,1,19,2); lookup(0,0,19,0);
            fault_at=-1;
            start(0,0,1,0); finish(0,10); check_prefix(0,1); lookup(0,1,19,0);
        end
        // Global reset discards validity even if a DDR write was partial.
        reset_all(); seed_guards(0); seed_sources(0,0);
        start(0,0,0,0); wait(m_axi_wvalid && m_axi_wready); reset_all();
        lookup(0,0,0,2); seed_sources(0,0);
        start(0,0,0,0); finish(0,10); check_prefix(0,0);
        mem.memory[(CACHE>>4)&MASK]^=128'd1;
        check_prefix(0,0,1); // The data checker must detect an actual corrupted beat.
        mem.memory[(CACHE>>4)&MASK]^=128'd1;
        check_prefix(0,0);
        start(2,0,0,0); finish(0,0); lookup(0,0,0,2);
        $display("PASS: %0d cache commands through vector DMA, exact DDR prefixes, faults, canaries and reset",commands);
        $finish;
    end
endmodule
