`timescale 1ns / 1ps
module attention_group_dma_tb #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4);
    integer active_heads=HEADS;
    logic cmd_single=0;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [12:0] cmd_tokens=0,cmd_position=0;
    logic [39:0] cmd_q_addr,cmd_k_addr,cmd_v_addr,cmd_y_addr;
    logic [5:0] errors;
    logic [31:0] cycles,read_beats,write_beats,read_wait;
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
    logic [1:0] fault=0;


    attention_group_dma #(.HEADS(HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS)) dut(.*);
    axi_test_memory #(.ADDRESS_BITS(19)) mem(.clk(clk),.resetn(resetn),.fault(fault),.araddr(m_axi_araddr),.arlen(m_axi_arlen),.arsize(m_axi_arsize),.arburst(m_axi_arburst),.arid(m_axi_arid),.arcache(m_axi_arcache),.arprot(m_axi_arprot),.arlock(m_axi_arlock),.arqos(m_axi_arqos),.arvalid(m_axi_arvalid),.arready(m_axi_arready),.rdata(m_axi_rdata),.rresp(m_axi_rresp),.rid(m_axi_rid),.rlast(m_axi_rlast),.rvalid(m_axi_rvalid),.rready(m_axi_rready),.awaddr(m_axi_awaddr),.awlen(m_axi_awlen),.awsize(m_axi_awsize),.awburst(m_axi_awburst),.awid(m_axi_awid),.awcache(m_axi_awcache),.awprot(m_axi_awprot),.awlock(m_axi_awlock),.awqos(m_axi_awqos),.awvalid(m_axi_awvalid),.awready(m_axi_awready),.wdata(m_axi_wdata),.wstrb(m_axi_wstrb),.wlast(m_axi_wlast),.wvalid(m_axi_wvalid),.wready(m_axi_wready),.bresp(m_axi_bresp),.bid(m_axi_bid),.bvalid(m_axi_bvalid),.bready(m_axi_bready));
    localparam integer MASK=(1<<19)-1;
    localparam logic [39:0] Q=40'h800000ff0,K=40'h80010fff0,V=40'h80030fff0,Y=40'h800500ff0;
    logic [127:0] expected[0:HEADS*16-1],beat;
    integer cases,total_tokens,length,position,flags,core_error,checked=0,ticks=0;
    integer fd,parsed; logic [15:0] ignored_probability;
    logic [39:0] destination;
    always @(posedge clk) begin
        ticks++;
        if (ticks>total_tokens*1024+cases*1024+1000000) $fatal(1,"Attention DMA timeout");
    end
    task automatic defaults;
        cmd_single=(active_heads==1); cmd_tokens=length; cmd_position=position;
        cmd_q_addr=Q; cmd_k_addr=K; cmd_v_addr=V; cmd_y_addr=Y; destination=Y;
    endtask
    task automatic canaries;
        mem.memory[((destination-16)>>4)&MASK]='1;
        mem.memory[((destination+active_heads*256)>>4)&MASK]='1;
    endtask
    task automatic launch;
        @(negedge clk); #1; if (!cmd_ready) $fatal(1,"Attention DMA not ready");
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish(input logic [5:0] want_error,input logic compare_data,input logic acknowledge);
        wait(done); @(negedge clk); #1;
        if (busy || errors!==want_error || mem.rc || mem.wc || mem.bc)
            $fatal(1,"Attention DMA completion error: got=%h expected=%h queues=%0d/%0d/%0d",errors,want_error,mem.rc,mem.wc,mem.bc);
        if (want_error[0]) begin
            if (cycles || read_beats || write_beats) $fatal(1,"Rejected attention descriptor did work");
        end else begin
            if (read_beats!=active_heads*16+length*32 || write_beats!=active_heads*16) $fatal(1,"Attention DMA beat counters wrong");
            if (compare_data) for(integer i=0;i<active_heads*16;i++)
                if(mem.memory[((destination+i*16)>>4)&MASK]!==expected[i])
                    $fatal(1,"Attention DMA data mismatch beat %0d got=%h expected=%h",i,mem.memory[((destination+i*16)>>4)&MASK],expected[i]);
            if(mem.memory[((destination-16)>>4)&MASK]!=='1 || mem.memory[((destination+active_heads*256)>>4)&MASK]!=='1)
                $fatal(1,"Attention DMA canary damaged");
        end
        repeat(3) @(negedge clk); #1; if(!done) $fatal(1,"Attention DMA done not sticky");
        if(acknowledge) begin ack=1; @(negedge clk); #1; ack=0; if(done) $fatal(1,"Attention DMA ACK failed"); end
        checked++;
    endtask
    task automatic ones;
        active_heads=HEADS; length=1; position=0; defaults();
        for(integer i=0;i<active_heads*16;i++) begin
            mem.memory[((Q+i*16)>>4)&MASK]={8{16'h3f80}};
            mem.memory[((K+i*16)>>4)&MASK]={8{16'h3f80}};
            mem.memory[((V+i*16)>>4)&MASK]={8{16'h3f80}};
            expected[i]={8{16'h3f80}};
        end
        canaries();
    endtask
    initial begin
        fd=$fopen("vectors.txt","r");
        if(!fd || $fscanf(fd,"%d",cases)!=1) $fatal(1,"Missing grouped DMA fixture sizes");
        total_tokens=cases*4096;
        repeat(3) @(negedge clk); #1; resetn=1;
        for(integer c=0;c<cases;c++) begin
            if($fscanf(fd,"%d %d %d %d",length,position,flags,core_error)!=4) $fatal(1,"Missing descriptor");
            active_heads=(flags&8) ? 1 : HEADS; core_error=core_error&4;
            for(integer i=0;i<active_heads*16;i++) begin
                if($fscanf(fd,"%h",beat)!=1) $fatal(1,"Missing Q");
                mem.memory[((Q+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<length*16;i++) begin
                if($fscanf(fd,"%h",beat)!=1) $fatal(1,"Missing K");
                mem.memory[((K+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<length*16;i++) begin
                if($fscanf(fd,"%h",beat)!=1) $fatal(1,"Missing V");
                mem.memory[((V+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<length*active_heads;i++)
                if($fscanf(fd,"%h",ignored_probability)!=1) $fatal(1,"Missing probability");
            for(integer i=0;i<active_heads*16;i++)
                if($fscanf(fd,"%h",expected[i])!=1) $fatal(1,"Missing Y");
            // DMA generates its own markers, so stream-fault fixture payloads
            // are normal arithmetic cases here.
            defaults(); if(c%2) begin cmd_y_addr=Q; destination=Q; end
            canaries(); launch();
            cmd_single=!cmd_single; cmd_tokens=0; cmd_position=8191; cmd_q_addr=0; cmd_k_addr=0; cmd_v_addr=0; cmd_y_addr=0;
            finish(6'(core_error<<1),1,c%3!=0);
            $display("PROFILE case=%0d heads=%0d tokens=%0d cycles=%0d read_beats=%0d write_beats=%0d read_wait=%0d",c,HEADS,length,cycles,read_beats,write_beats,read_wait);
        end
        for(integer f=1;f<=3;f++) begin
            ones(); fault=2'(f); launch(); finish(f==2 ? 6'd32 : 6'd16,1,0);
        end
        fault=0; ones(); launch(); finish(0,1,0); // Recovery without ACK, including stale core errors.
        begin
            integer ar_before,aw_before;
            ar_before=mem.accepted_ar; aw_before=mem.accepted_aw;
            for(integer i=0;i<22;i++) begin
                ones();
                case(i)
                    0:cmd_tokens=0;
                    1:cmd_tokens=4097;
                    2:cmd_position=1;
                    3:cmd_q_addr=Q+1;
                    4:cmd_k_addr=K+1;
                    5:cmd_v_addr=V+1;
                    6:cmd_y_addr=Y+1;
                    7:cmd_q_addr=40'h7fffffff0;
                    8:cmd_k_addr=40'h7fffffff0;
                    9:cmd_v_addr=40'h7fffffff0;
                    10:cmd_y_addr=40'h7fffffff0;
                    11:cmd_q_addr=40'h87ffffff0;
                    12:cmd_k_addr=40'h87ffffff0;
                    13:cmd_v_addr=40'h87ffffff0;
                    14:cmd_y_addr=40'h87ffffff0;
                    15:cmd_y_addr=K;
                    16:cmd_y_addr=V;
                    17:cmd_y_addr=Q+16;
                    18:cmd_y_addr=Q-16;
                    19:cmd_y_addr=K-16;
                    20:cmd_y_addr=V-16;
                    21:cmd_k_addr=40'hfffffffff0;
                endcase
                launch(); defaults(); // Poison live ports with a valid descriptor after invalid acceptance.
                repeat(2) @(negedge clk); #1;
                if(!busy || done || m_axi_arvalid || m_axi_awvalid)
                    $fatal(1,"Invalid descriptor escaped staged validation");
                finish(1,0,0);
            end
            if(mem.accepted_ar!=ar_before || mem.accepted_aw!=aw_before) $fatal(1,"Rejected attention descriptor issued AXI");
        end
        // Each input and the output may end exactly at the reservation limit.
        for(integer i=0;i<4;i++) begin
            ones();
            begin
                logic [39:0] edge_addr;
                edge_addr=40'h880000000-((i==0 || i==3) ? active_heads*256 : 256);
                for(integer j=0;j<active_heads*16;j++) mem.memory[((edge_addr+j*16)>>4)&MASK]={8{16'h3f80}};
                case(i)
                    0:cmd_q_addr=edge_addr;
                    1:cmd_k_addr=edge_addr;
                    2:cmd_v_addr=edge_addr;
                    3:begin cmd_y_addr=edge_addr; destination=cmd_y_addr; canaries(); end
                endcase
            end
            launch(); finish(0,1,0);
        end
        // Single-query mode keeps its shorter Q/Y span and exact Q in-place alias.
        ones(); active_heads=1; defaults(); canaries(); launch(); finish(0,1,1);
        ones(); active_heads=1; defaults(); cmd_y_addr=Q; destination=Q; canaries();
        launch(); finish(0,1,1);
        // Abort in each newly separated descriptor phase, then reuse cleanly.
        for(integer phase=0;phase<3;phase++) begin
            ones(); launch();
            case(phase)
                0: if(dut.state!==dut.PREPARE) $fatal(1,"Missing PREPARE phase");
                1: wait(dut.state==dut.VALIDATE);
                2: wait(dut.state==dut.CHECK);
            endcase
            if(phase!=0) @(negedge clk);
            #1; resetn=0;
            repeat(3) @(negedge clk); #1;
            if(busy || done || errors || m_axi_arvalid || m_axi_awvalid || m_axi_wvalid)
                $fatal(1,"Attention DMA descriptor-phase reset failed");
            resetn=1; ones(); launch(); finish(0,1,1);
        end
        // System-level reset also resets the AXI peer and abandons outstanding
        // traffic. This is not a claim of safe master-only reset on a live bus.
        ones(); launch(); wait(m_axi_arvalid); @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if(busy || done || m_axi_arvalid || m_axi_awvalid || m_axi_wvalid) $fatal(1,"Attention DMA reset failed");
        resetn=1; ones(); launch(); finish(0,1,1);
        ones(); launch(); wait(dut.core.v_ready); repeat(5) @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1; resetn=1; ones(); launch(); finish(0,1,1);
        $display("PASS: %0d grouped attention DMA commands at %0d heads, exact DDR results, canaries, faults, aliases and reset",checked,HEADS);
        $finish;
    end
endmodule
