`timescale 1ns / 1ps
module lm_head_parallel_dma_tb;
    import bitnet_board_pkg::*;
    import bitnet_layer_pkg::EMBEDDING_OFFSET;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done,cmd_capture=0;
    always #5 clk=~clk;
    logic [39:0] cmd_hidden_addr=0,cmd_logits_addr=0;
    logic [31:0] cmd_first_row=0,cmd_rows=0,selected_token,completed_rows,cycles,read_beats,write_beats;
    logic [15:0] selected_logit;
    logic [3:0] errors;
    logic [2:0] engine_errors;
    logic [39:0] m_axi_araddr [2];
    logic [7:0] m_axi_arlen [2];
    logic [2:0] m_axi_arsize [2];
    logic [1:0] m_axi_arburst [2];
    logic [5:0] m_axi_arid [2];
    logic [3:0] m_axi_arcache [2];
    logic [2:0] m_axi_arprot [2];
    logic m_axi_arlock [2];
    logic [3:0] m_axi_arqos [2];
    logic m_axi_arvalid [2], m_axi_arready [2];
    logic [127:0] m_axi_rdata [2];
    logic [1:0] m_axi_rresp [2];
    logic [5:0] m_axi_rid [2];
    logic m_axi_rlast [2], m_axi_rvalid [2], m_axi_rready [2];
    logic [39:0] m_axi_awaddr [2];
    logic [7:0] m_axi_awlen [2];
    logic [2:0] m_axi_awsize [2];
    logic [1:0] m_axi_awburst [2];
    logic [5:0] m_axi_awid [2];
    logic [3:0] m_axi_awcache [2];
    logic [2:0] m_axi_awprot [2];
    logic m_axi_awlock [2];
    logic [3:0] m_axi_awqos [2];
    logic m_axi_awvalid [2], m_axi_awready [2];
    logic [127:0] m_axi_wdata [2];
    logic [15:0] m_axi_wstrb [2];
    logic m_axi_wlast [2], m_axi_wvalid [2], m_axi_wready [2];
    logic [1:0] m_axi_bresp [2];
    logic [5:0] m_axi_bid [2];
    logic m_axi_bvalid [2], m_axi_bready [2];
    logic [1:0] fault[2];

    lm_head_parallel_dma dut(.*);
    axi_test_memory #(.ADDRESS_BITS(18)) mem0(.clk(clk),.resetn(resetn),.fault(fault[0]),.araddr(m_axi_araddr[0]),.arlen(m_axi_arlen[0]),.arsize(m_axi_arsize[0]),.arburst(m_axi_arburst[0]),.arid(m_axi_arid[0]),.arcache(m_axi_arcache[0]),.arprot(m_axi_arprot[0]),.arlock(m_axi_arlock[0]),.arqos(m_axi_arqos[0]),.arvalid(m_axi_arvalid[0]),.arready(m_axi_arready[0]),.rdata(m_axi_rdata[0]),.rresp(m_axi_rresp[0]),.rid(m_axi_rid[0]),.rlast(m_axi_rlast[0]),.rvalid(m_axi_rvalid[0]),.rready(m_axi_rready[0]),.awaddr(m_axi_awaddr[0]),.awlen(m_axi_awlen[0]),.awsize(m_axi_awsize[0]),.awburst(m_axi_awburst[0]),.awid(m_axi_awid[0]),.awcache(m_axi_awcache[0]),.awprot(m_axi_awprot[0]),.awlock(m_axi_awlock[0]),.awqos(m_axi_awqos[0]),.awvalid(m_axi_awvalid[0]),.awready(m_axi_awready[0]),.wdata(m_axi_wdata[0]),.wstrb(m_axi_wstrb[0]),.wlast(m_axi_wlast[0]),.wvalid(m_axi_wvalid[0]),.wready(m_axi_wready[0]),.bresp(m_axi_bresp[0]),.bid(m_axi_bid[0]),.bvalid(m_axi_bvalid[0]),.bready(m_axi_bready[0]));
    axi_test_memory #(.ADDRESS_BITS(18)) mem1(.clk(clk),.resetn(resetn),.fault(fault[1]),.araddr(m_axi_araddr[1]),.arlen(m_axi_arlen[1]),.arsize(m_axi_arsize[1]),.arburst(m_axi_arburst[1]),.arid(m_axi_arid[1]),.arcache(m_axi_arcache[1]),.arprot(m_axi_arprot[1]),.arlock(m_axi_arlock[1]),.arqos(m_axi_arqos[1]),.arvalid(m_axi_arvalid[1]),.arready(m_axi_arready[1]),.rdata(m_axi_rdata[1]),.rresp(m_axi_rresp[1]),.rid(m_axi_rid[1]),.rlast(m_axi_rlast[1]),.rvalid(m_axi_rvalid[1]),.rready(m_axi_rready[1]),.awaddr(m_axi_awaddr[1]),.awlen(m_axi_awlen[1]),.awsize(m_axi_awsize[1]),.awburst(m_axi_awburst[1]),.awid(m_axi_awid[1]),.awcache(m_axi_awcache[1]),.awprot(m_axi_awprot[1]),.awlock(m_axi_awlock[1]),.awqos(m_axi_awqos[1]),.awvalid(m_axi_awvalid[1]),.awready(m_axi_awready[1]),.wdata(m_axi_wdata[1]),.wstrb(m_axi_wstrb[1]),.wlast(m_axi_wlast[1]),.wvalid(m_axi_wvalid[1]),.wready(m_axi_wready[1]),.bresp(m_axi_bresp[1]),.bid(m_axi_bid[1]),.bvalid(m_axi_bvalid[1]),.bready(m_axi_bready[1]));
    localparam integer MASK=(1<<18)-1;
    localparam logic [39:0] X=40'(SCRATCH_BASE+41'h10ff0),Y=40'(SCRATCH_BASE+41'h30ff0);
    logic [127:0] xcopy[0:319],wcopy[0:10559],expected[0:31];
    logic [127:0] beat;
    logic [31:0] first,winner;
    logic [15:0] best;
    logic [39:0] weights_addr,output_addr;
    integer fd,ncases,n,cap,inplace,fmode,ee,parsed,out_beats,commands=0;
    integer start_ar,start_aw,target,left_rows,split;
    always_comb begin
        fault[0]=target==0 ? 2'(fmode) : 2'd0;
        fault[1]=target==1 ? 2'(fmode) : 2'd0;
    end
    task automatic launch;
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"not ready"); cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish(input integer expected_errors);
        wait(done); @(negedge clk); #1;
        if(busy || errors!==4'(expected_errors) || mem0.rc || mem0.wc || mem0.bc || mem1.rc || mem1.wc || mem1.bc)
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
        fmode=0; target=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        fd=$fopen("vectors.txt","r"); if(!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",ncases); if(parsed!=1) $fatal(1,"bad count");
        repeat(ncases) begin
            parsed=$fscanf(fd,"%h %d %d %d %d %d %d %h %h",first,n,cap,inplace,fmode,target,ee,winner,best);
            if(parsed!=9 || n>33) $fatal(1,"bad header");
            out_beats=(n+7)/8; weights_addr=40'(DDR_BASE+EMBEDDING_OFFSET+41'(first)*5120);
            output_addr=inplace ? X : Y; split=n>8 && !inplace; left_rows=split ? ((n/2+7)/8)*8 : n;
            for(integer i=0;i<320;i=i+1) begin
                parsed=$fscanf(fd,"%h",beat); if(parsed!=1) $fatal(1,"hidden fixture");
                xcopy[i]=beat; mem0.memory[((X+i*16)>>4)&MASK]=beat; mem1.memory[((X+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<n*320;i=i+1) begin
                parsed=$fscanf(fd,"%h",beat); if(parsed!=1) $fatal(1,"weight fixture");
                wcopy[i]=beat; mem0.memory[((weights_addr+i*16)>>4)&MASK]=beat; mem1.memory[((weights_addr+i*16)>>4)&MASK]=beat;
            end
            for(integer i=0;i<out_beats;i=i+1) begin
                parsed=$fscanf(fd,"%h",expected[i]); if(parsed!=1) $fatal(1,"logit fixture");
                if(!inplace) begin mem0.memory[((output_addr+i*16)>>4)&MASK]='1; mem1.memory[((output_addr+i*16)>>4)&MASK]='1; end
            end
            mem0.memory[((output_addr-16)>>4)&MASK]='1; mem1.memory[((output_addr-16)>>4)&MASK]='1;
            // An in-place result ends inside the hidden vector: preserve that
            // next input beat as its canary rather than overwriting the input.
            if(!inplace) begin mem0.memory[((output_addr+out_beats*16)>>4)&MASK]='1; mem1.memory[((output_addr+out_beats*16)>>4)&MASK]='1; end
            cmd_first_row=first; cmd_rows=32'(n); cmd_hidden_addr=X;
            cmd_capture=cap!=0; cmd_logits_addr=cap ? output_addr : 40'hffffffffff;
            start_ar=mem0.accepted_ar+mem1.accepted_ar; start_aw=mem0.accepted_aw+mem1.accepted_aw;
            launch();
            cmd_first_row=128256; cmd_rows=0; cmd_hidden_addr=0; cmd_logits_addr=0; cmd_capture=!cmd_capture;
            repeat(30) @(negedge clk); #1;
            if(!busy) $fatal(1,"command unexpectedly short");
            cmd_valid=1; ack=1; repeat(3) @(negedge clk); #1; cmd_valid=0; ack=0;
            finish(ee);
            if(completed_rows!==32'(n) || read_beats!==32'(320*(1+split)+n*320) || write_beats!==32'(cap ? out_beats : 0))
                $fatal(1,"wrong DMA counts");
            if(!ee && (selected_token!==winner || selected_logit!==best)) $fatal(1,"wrong selection");
            if(!cap && mem0.accepted_aw+mem1.accepted_aw!=start_aw) $fatal(1,"disabled capture issued write");
            if(cap) for(integer i=0;i<out_beats;i=i+1) begin
                if(i<left_rows/8 || !split) begin
                    if(mem0.memory[((output_addr+i*16)>>4)&MASK]!==expected[i]) $fatal(1,"left capture %d",i);
                    if(!inplace && mem1.memory[((output_addr+i*16)>>4)&MASK]!=='1) $fatal(1,"right crossed partition");
                end else begin
                    if(mem1.memory[((output_addr+i*16)>>4)&MASK]!==expected[i]) $fatal(1,"right capture %d",i);
                    if(mem0.memory[((output_addr+i*16)>>4)&MASK]!=='1) $fatal(1,"left crossed partition");
                end
            end
            if(mem0.memory[((output_addr-16)>>4)&MASK]!=='1 || mem1.memory[((output_addr-16)>>4)&MASK]!=='1)
                $fatal(1,"leading canary");
            if(!inplace && (mem0.memory[((output_addr+out_beats*16)>>4)&MASK]!=='1 ||
                           mem1.memory[((output_addr+out_beats*16)>>4)&MASK]!=='1)) $fatal(1,"trailing canary");
            for(integer i=0;i<320;i=i+1) begin
                if((!inplace || !cap || i>=out_beats) && mem0.memory[((X+i*16)>>4)&MASK]!==xcopy[i]) $fatal(1,"left hidden modified");
                if(mem1.memory[((X+i*16)>>4)&MASK]!==xcopy[i]) $fatal(1,"right hidden modified");
            end
            for(integer i=0;i<n*320;i=i+1)
                if(mem0.memory[((weights_addr+i*16)>>4)&MASK]!==wcopy[i] ||
                   mem1.memory[((weights_addr+i*16)>>4)&MASK]!==wcopy[i]) $fatal(1,"model weight modified");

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
            start_ar=mem0.accepted_ar+mem1.accepted_ar; start_aw=mem0.accepted_aw+mem1.accepted_aw;
            launch();
            cmd_first_row=0; cmd_rows=1; cmd_hidden_addr=X; cmd_logits_addr=Y; cmd_capture=0;
            finish(1);
            if(cycles!==2) $fatal(1,"parallel controller invalid validation cadence");
            if(mem0.accepted_ar+mem1.accepted_ar!=start_ar || mem0.accepted_aw+mem1.accepted_aw!=start_aw || read_beats || write_beats)
                $fatal(1,"invalid descriptor touched AXI");
        end
        // Joint reset of DMA and AXI peer while transactions are in flight.
        cmd_first_row=0; cmd_rows=1; cmd_hidden_addr=X; cmd_logits_addr=Y; cmd_capture=1;
        for(integer i=0;i<320;i=i+1) begin
            mem0.memory[((X+i*16)>>4)&MASK]={8{16'h3f80}}; mem1.memory[((X+i*16)>>4)&MASK]={8{16'h3f80}};
            mem0.memory[((DDR_BASE+EMBEDDING_OFFSET+i*16)>>4)&MASK]={8{16'h3f80}}; mem1.memory[((DDR_BASE+EMBEDDING_OFFSET+i*16)>>4)&MASK]={8{16'h3f80}};
        end
        launch(); repeat(100) @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if(busy || done || errors || m_axi_arvalid[0] || m_axi_arvalid[1] || m_axi_awvalid[0] || m_axi_awvalid[1] || m_axi_wvalid[0] || m_axi_wvalid[1]) $fatal(1,"reset failed");
        resetn=1; launch(); finish(0);
        if(selected_token!==0 || selected_logit!==16'h4520) $fatal(1,"reset recovery result");
        $display("PASS: %0d parallel LM-head DMA commands, exact logits/argmax, bounds, canaries, AXI faults and reset",commands);
        $finish;
    end
    initial begin #100000000; $fatal(1,"watchdog"); end
endmodule
