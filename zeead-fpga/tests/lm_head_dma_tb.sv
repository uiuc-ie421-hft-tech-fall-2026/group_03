`timescale 1ns / 1ps
module lm_head_dma_tb;
    import bitnet_board_pkg::*;
    import bitnet_layer_pkg::EMBEDDING_OFFSET;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done,cmd_capture=0;
    always #5 clk=~clk;
    logic [39:0] cmd_hidden_addr=0,cmd_logits_addr=0;
    logic [31:0] cmd_first_row=0,cmd_rows=0,selected_token,completed_rows,cycles,read_beats,write_beats;
    logic [15:0] selected_logit;
    logic [3:0] errors;
    logic [2:0] engine_errors;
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

    lm_head_dma dut(.*);
    axi_test_memory #(.ADDRESS_BITS(18)) mem(.clk(clk),.resetn(resetn),.fault(fault),.araddr(m_axi_araddr),.arlen(m_axi_arlen),.arsize(m_axi_arsize),.arburst(m_axi_arburst),.arid(m_axi_arid),.arcache(m_axi_arcache),.arprot(m_axi_arprot),.arlock(m_axi_arlock),.arqos(m_axi_arqos),.arvalid(m_axi_arvalid),.arready(m_axi_arready),.rdata(m_axi_rdata),.rresp(m_axi_rresp),.rid(m_axi_rid),.rlast(m_axi_rlast),.rvalid(m_axi_rvalid),.rready(m_axi_rready),.awaddr(m_axi_awaddr),.awlen(m_axi_awlen),.awsize(m_axi_awsize),.awburst(m_axi_awburst),.awid(m_axi_awid),.awcache(m_axi_awcache),.awprot(m_axi_awprot),.awlock(m_axi_awlock),.awqos(m_axi_awqos),.awvalid(m_axi_awvalid),.awready(m_axi_awready),.wdata(m_axi_wdata),.wstrb(m_axi_wstrb),.wlast(m_axi_wlast),.wvalid(m_axi_wvalid),.wready(m_axi_wready),.bresp(m_axi_bresp),.bid(m_axi_bid),.bvalid(m_axi_bvalid),.bready(m_axi_bready));
    localparam integer MASK=(1<<18)-1;
    localparam logic [39:0] X=40'(SCRATCH_BASE+41'h10ff0),Y=40'(SCRATCH_BASE+41'h30ff0);
    logic [127:0] xcopy[0:319],wcopy[0:8191],expected[0:31];
    logic [127:0] beat;
    logic [31:0] first,winner;
    logic [15:0] best;
    logic [39:0] weights_addr,output_addr;
    integer fd,ncases,n,cap,inplace,fmode,ee,parsed,out_beats,commands=0;
    integer start_ar,start_aw;
    always_comb begin
        if(fmode==4) fault=dut.head.hidden_ready ? 2'd1 : 2'd0;
        else if(fmode==5) fault=busy && !dut.head.hidden_ready ? 2'd1 : 2'd0;
        else fault=2'(fmode);
    end
    task automatic launch;
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"not ready"); cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish(input integer expected_errors);
        wait(done); @(negedge clk); #1;
        if(busy || errors!==4'(expected_errors) || mem.rc || mem.wc || mem.bc)
            $fatal(1,"case %d incomplete drain/errors %h expected %h",commands,errors,expected_errors);
        if(expected_errors && (selected_token!==32'hffffffff || selected_logit!==0))
            $fatal(1,"fault published token");
        repeat(2) @(negedge clk); #1;
        if(!done) $fatal(1,"completion not held");
        ack=1; @(negedge clk); #1; ack=0;
        if(done) $fatal(1,"ACK did not clear completion");
        commands=commands+1;
    endtask
    initial begin
        fmode=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        fd=$fopen("vectors.txt","r"); if(!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",ncases); if(parsed!=1) $fatal(1,"bad count");
        repeat(ncases) begin
            parsed=$fscanf(fd,"%h %d %d %d %d %d %h %h",first,n,cap,inplace,fmode,ee,winner,best);
            if(parsed!=8 || n>25) $fatal(1,"bad header");
            out_beats=(n+7)/8; weights_addr=40'(DDR_BASE+EMBEDDING_OFFSET+41'(first)*5120);
            output_addr=inplace ? X : Y;
            for(integer i=0;i<320;i=i+1) begin
                parsed=$fscanf(fd,"%h",beat); if(parsed!=1) $fatal(1,"hidden fixture");
                xcopy[i]=beat; mem.memory[((X+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<n*320;i=i+1) begin
                parsed=$fscanf(fd,"%h",beat); if(parsed!=1) $fatal(1,"weight fixture");
                wcopy[i]=beat; mem.memory[((weights_addr+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<out_beats;i=i+1) begin
                parsed=$fscanf(fd,"%h",expected[i]); if(parsed!=1) $fatal(1,"logit fixture");
                if(!inplace) mem.memory[((output_addr+i*16)>>4)&MASK]='1;
            end
            mem.memory[((output_addr-16)>>4)&MASK]='1;
            // An in-place result ends inside the hidden vector: preserve that
            // next input beat as its canary rather than overwriting the input.
            if(!inplace) mem.memory[((output_addr+out_beats*16)>>4)&MASK]='1;
            cmd_first_row=first; cmd_rows=32'(n); cmd_hidden_addr=X;
            cmd_capture=cap!=0; cmd_logits_addr=cap ? output_addr : 40'hffffffffff;
            start_ar=mem.accepted_ar; start_aw=mem.accepted_aw;
            launch();
            cmd_first_row=128256; cmd_rows=0; cmd_hidden_addr=0; cmd_logits_addr=0; cmd_capture=!cmd_capture;
            repeat(30) @(negedge clk); #1;
            if(!busy) $fatal(1,"command unexpectedly short");
            cmd_valid=1; ack=1; repeat(3) @(negedge clk); #1; cmd_valid=0; ack=0;
            finish(ee);
            if(completed_rows!==32'(n) || read_beats!==32'(320+n*320) || write_beats!==32'(cap ? out_beats : 0))
                $fatal(1,"wrong DMA counts");
            if(!ee && (selected_token!==winner || selected_logit!==best)) $fatal(1,"wrong selection");
            if(!cap && mem.accepted_aw!=start_aw) $fatal(1,"disabled capture issued write");
            if(cap) for(integer i=0;i<out_beats;i=i+1)
                if(mem.memory[((output_addr+i*16)>>4)&MASK]!==expected[i]) $fatal(1,"captured logit %d",i);
            if(mem.memory[((output_addr-16)>>4)&MASK]!=='1) $fatal(1,"leading canary");
            if(!inplace && mem.memory[((output_addr+out_beats*16)>>4)&MASK]!=='1) $fatal(1,"trailing canary");
            for(integer i=0;i<320;i=i+1)
                if((!inplace || !cap || i>=out_beats) && mem.memory[((X+i*16)>>4)&MASK]!==xcopy[i]) $fatal(1,"hidden modified");
            for(integer i=0;i<n*320;i=i+1)
                if(mem.memory[((weights_addr+i*16)>>4)&MASK]!==wcopy[i]) $fatal(1,"model weight modified");
        end
        $fclose(fd); fmode=0;
        for(integer i=0;i<10;i=i+1) begin
            cmd_first_row=0; cmd_rows=1; cmd_hidden_addr=X; cmd_logits_addr=Y; cmd_capture=1;
            case(i)
                0: cmd_rows=0;
                1: cmd_first_row=128256;
                2: begin cmd_first_row=128255; cmd_rows=2; end
                3: cmd_rows=32'hffffffff;
                4: cmd_hidden_addr=X+1;
                5: cmd_hidden_addr=40'(DDR_BASE);
                6: cmd_hidden_addr=40'(SCRATCH_BASE+SCRATCH_BYTES-16);
                7: cmd_logits_addr=Y+1;
                8: cmd_logits_addr=40'(DDR_BASE+EMBEDDING_OFFSET);
                9: begin cmd_rows=9; cmd_logits_addr=40'(SCRATCH_BASE+SCRATCH_BYTES-16); end
            endcase
            start_ar=mem.accepted_ar; start_aw=mem.accepted_aw;
            launch();
            cmd_first_row=0; cmd_rows=1; cmd_hidden_addr=X; cmd_logits_addr=Y; cmd_capture=0;
            finish(1);
            if(cycles!==2) $fatal(1,"invalid descriptor validation cadence");
            if(mem.accepted_ar!=start_ar || mem.accepted_aw!=start_aw || read_beats || write_beats)
                $fatal(1,"invalid descriptor touched AXI");
        end
        // Joint reset of DMA and AXI peer while transactions are in flight.
        cmd_first_row=0; cmd_rows=1; cmd_hidden_addr=X; cmd_logits_addr=Y; cmd_capture=1;
        for(integer i=0;i<320;i=i+1) begin
            mem.memory[((X+i*16)>>4)&MASK]={8{16'h3f80}};
            mem.memory[((DDR_BASE+EMBEDDING_OFFSET+i*16)>>4)&MASK]={8{16'h3f80}};
        end
        launch(); repeat(100) @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if(busy || done || errors || m_axi_arvalid || m_axi_awvalid || m_axi_wvalid) $fatal(1,"reset failed");
        resetn=1; launch(); finish(0);
        if(selected_token!==0 || selected_logit!==16'h4520) $fatal(1,"reset recovery result");
        $display("PASS: %0d LM-head DMA commands, exact logits/argmax, bounds, canaries, AXI faults and reset",commands);
        $finish;
    end
    initial begin #100000000; $fatal(1,"watchdog"); end
endmodule
