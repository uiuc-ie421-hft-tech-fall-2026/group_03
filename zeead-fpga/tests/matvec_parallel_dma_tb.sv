`timescale 1ns / 1ps
module matvec_parallel_dma_tb #(parameter RADIX3=1, PORTS=2, SHARED_QUANT=0, LUT_MUL=0);
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,busy,done,ack=0;
    logic [39:0] cmd_activation_addr,cmd_weight_addr,cmd_result_addr;
    logic [15:0] cmd_cols=0,cmd_rows=0;
    logic cmd_int16=0;
    logic cmd_bf16_output=0,cmd_bf16_input=0;
    logic signed [8:0] cmd_shift=0;
    logic [15:0] cmd_weight_scale=0;
    logic cmd_scale_from_ddr=0;
    logic [39:0] cmd_scale_addr=0;
    integer resident_scale=0;
    logic [8:0] errors;
    logic [31:0] cycles,read_beats,write_beats,read_wait,compute_stalls;
    logic [39:0] m_axi_araddr [4];
    logic [7:0] m_axi_arlen [4];
    logic [2:0] m_axi_arsize [4];
    logic [1:0] m_axi_arburst [4];
    logic [5:0] m_axi_arid [4];
    logic [3:0] m_axi_arcache [4];
    logic [2:0] m_axi_arprot [4];
    logic m_axi_arlock [4];
    logic [3:0] m_axi_arqos [4];
    logic m_axi_arvalid [4];
    logic m_axi_arready [4];
    logic [127:0] m_axi_rdata [4];
    logic [1:0] m_axi_rresp [4];
    logic [5:0] m_axi_rid [4];
    logic m_axi_rlast [4], m_axi_rvalid [4];
    logic m_axi_rready [4];
    logic [39:0] m_axi_awaddr [4];
    logic [7:0] m_axi_awlen [4];
    logic [2:0] m_axi_awsize [4];
    logic [1:0] m_axi_awburst [4];
    logic [5:0] m_axi_awid [4];
    logic [3:0] m_axi_awcache [4];
    logic [2:0] m_axi_awprot [4];
    logic m_axi_awlock [4];
    logic [3:0] m_axi_awqos [4];
    logic m_axi_awvalid [4];
    logic m_axi_awready [4];
    logic [127:0] m_axi_wdata [4];
    logic [15:0] m_axi_wstrb [4];
    logic m_axi_wlast [4], m_axi_wvalid [4];
    logic m_axi_wready [4];
    logic [1:0] m_axi_bresp [4];
    logic [5:0] m_axi_bid [4];
    logic m_axi_bvalid [4];
    logic m_axi_bready [4];
    logic [1:0] fault=0;
    integer fault_target=-1;
    wire [1:0] fault0=fault_target==4 ? 2'd1 : fault_target>=0 && fault_target!=0 ? 2'd0 : fault;
    wire [1:0] fault1=fault_target==4 ? 2'd2 : fault_target>=0 && fault_target!=1 ? 2'd0 : fault;
    wire [1:0] fault2=fault_target==4 ? 2'd1 : fault_target>=0 && fault_target!=2 ? 2'd0 : fault;
    wire [1:0] fault3=fault_target==4 ? 2'd2 : fault_target>=0 && fault_target!=3 ? 2'd0 : fault;
    matvec_parallel_dma #(.RADIX3(RADIX3),.PORTS(PORTS),.SHARED_QUANT(SHARED_QUANT),.MUL_STYLE(LUT_MUL ? "lut" : "dsp")) dut(
        .m_axi_araddr(m_axi_araddr[0:PORTS-1]),
        .m_axi_arlen(m_axi_arlen[0:PORTS-1]),
        .m_axi_arsize(m_axi_arsize[0:PORTS-1]),
        .m_axi_arburst(m_axi_arburst[0:PORTS-1]),
        .m_axi_arid(m_axi_arid[0:PORTS-1]),
        .m_axi_arcache(m_axi_arcache[0:PORTS-1]),
        .m_axi_arprot(m_axi_arprot[0:PORTS-1]),
        .m_axi_arlock(m_axi_arlock[0:PORTS-1]),
        .m_axi_arqos(m_axi_arqos[0:PORTS-1]),
        .m_axi_arvalid(m_axi_arvalid[0:PORTS-1]),
        .m_axi_arready(m_axi_arready[0:PORTS-1]),
        .m_axi_rdata(m_axi_rdata[0:PORTS-1]),
        .m_axi_rresp(m_axi_rresp[0:PORTS-1]),
        .m_axi_rid(m_axi_rid[0:PORTS-1]),
        .m_axi_rlast(m_axi_rlast[0:PORTS-1]),
        .m_axi_rvalid(m_axi_rvalid[0:PORTS-1]),
        .m_axi_rready(m_axi_rready[0:PORTS-1]),
        .m_axi_awaddr(m_axi_awaddr[0:PORTS-1]),
        .m_axi_awlen(m_axi_awlen[0:PORTS-1]),
        .m_axi_awsize(m_axi_awsize[0:PORTS-1]),
        .m_axi_awburst(m_axi_awburst[0:PORTS-1]),
        .m_axi_awid(m_axi_awid[0:PORTS-1]),
        .m_axi_awcache(m_axi_awcache[0:PORTS-1]),
        .m_axi_awprot(m_axi_awprot[0:PORTS-1]),
        .m_axi_awlock(m_axi_awlock[0:PORTS-1]),
        .m_axi_awqos(m_axi_awqos[0:PORTS-1]),
        .m_axi_awvalid(m_axi_awvalid[0:PORTS-1]),
        .m_axi_awready(m_axi_awready[0:PORTS-1]),
        .m_axi_wdata(m_axi_wdata[0:PORTS-1]),
        .m_axi_wstrb(m_axi_wstrb[0:PORTS-1]),
        .m_axi_wlast(m_axi_wlast[0:PORTS-1]),
        .m_axi_wvalid(m_axi_wvalid[0:PORTS-1]),
        .m_axi_wready(m_axi_wready[0:PORTS-1]),
        .m_axi_bresp(m_axi_bresp[0:PORTS-1]),
        .m_axi_bid(m_axi_bid[0:PORTS-1]),
        .m_axi_bvalid(m_axi_bvalid[0:PORTS-1]),
        .m_axi_bready(m_axi_bready[0:PORTS-1]),
        .*);
    for(genvar p=PORTS;p<4;p++) begin : unused
        assign m_axi_araddr[p]='0;
        assign m_axi_arlen[p]='0;
        assign m_axi_arsize[p]='0;
        assign m_axi_arburst[p]='0;
        assign m_axi_arid[p]='0;
        assign m_axi_arcache[p]='0;
        assign m_axi_arprot[p]='0;
        assign m_axi_arlock[p]='0;
        assign m_axi_arqos[p]='0;
        assign m_axi_arvalid[p]='0;
        assign m_axi_rready[p]='0;
        assign m_axi_awaddr[p]='0;
        assign m_axi_awlen[p]='0;
        assign m_axi_awsize[p]='0;
        assign m_axi_awburst[p]='0;
        assign m_axi_awid[p]='0;
        assign m_axi_awcache[p]='0;
        assign m_axi_awprot[p]='0;
        assign m_axi_awlock[p]='0;
        assign m_axi_awqos[p]='0;
        assign m_axi_awvalid[p]='0;
        assign m_axi_wdata[p]='0;
        assign m_axi_wstrb[p]='0;
        assign m_axi_wlast[p]='0;
        assign m_axi_wvalid[p]='0;
        assign m_axi_bready[p]='0;
    end
    function integer weight_beats(input integer columns,row_count);
        return row_count*(RADIX3 ? (columns+79)/80 : columns/64);
    endfunction
    axi_test_memory mem0(.clk(clk),.resetn(resetn),.fault(fault0),.araddr(m_axi_araddr[0]), .arlen(m_axi_arlen[0]), .arsize(m_axi_arsize[0]), .arburst(m_axi_arburst[0]), .arid(m_axi_arid[0]), .arcache(m_axi_arcache[0]), .arprot(m_axi_arprot[0]), .arlock(m_axi_arlock[0]), .arqos(m_axi_arqos[0]), .arvalid(m_axi_arvalid[0]), .arready(m_axi_arready[0]), .rdata(m_axi_rdata[0]), .rresp(m_axi_rresp[0]), .rid(m_axi_rid[0]), .rlast(m_axi_rlast[0]), .rvalid(m_axi_rvalid[0]), .rready(m_axi_rready[0]), .awaddr(m_axi_awaddr[0]), .awlen(m_axi_awlen[0]), .awsize(m_axi_awsize[0]), .awburst(m_axi_awburst[0]), .awid(m_axi_awid[0]), .awcache(m_axi_awcache[0]), .awprot(m_axi_awprot[0]), .awlock(m_axi_awlock[0]), .awqos(m_axi_awqos[0]), .awvalid(m_axi_awvalid[0]), .awready(m_axi_awready[0]), .wdata(m_axi_wdata[0]), .wstrb(m_axi_wstrb[0]), .wlast(m_axi_wlast[0]), .wvalid(m_axi_wvalid[0]), .wready(m_axi_wready[0]), .bresp(m_axi_bresp[0]), .bid(m_axi_bid[0]), .bvalid(m_axi_bvalid[0]), .bready(m_axi_bready[0]));
    axi_test_memory mem1(.clk(clk),.resetn(resetn),.fault(fault1),.araddr(m_axi_araddr[1]), .arlen(m_axi_arlen[1]), .arsize(m_axi_arsize[1]), .arburst(m_axi_arburst[1]), .arid(m_axi_arid[1]), .arcache(m_axi_arcache[1]), .arprot(m_axi_arprot[1]), .arlock(m_axi_arlock[1]), .arqos(m_axi_arqos[1]), .arvalid(m_axi_arvalid[1]), .arready(m_axi_arready[1]), .rdata(m_axi_rdata[1]), .rresp(m_axi_rresp[1]), .rid(m_axi_rid[1]), .rlast(m_axi_rlast[1]), .rvalid(m_axi_rvalid[1]), .rready(m_axi_rready[1]), .awaddr(m_axi_awaddr[1]), .awlen(m_axi_awlen[1]), .awsize(m_axi_awsize[1]), .awburst(m_axi_awburst[1]), .awid(m_axi_awid[1]), .awcache(m_axi_awcache[1]), .awprot(m_axi_awprot[1]), .awlock(m_axi_awlock[1]), .awqos(m_axi_awqos[1]), .awvalid(m_axi_awvalid[1]), .awready(m_axi_awready[1]), .wdata(m_axi_wdata[1]), .wstrb(m_axi_wstrb[1]), .wlast(m_axi_wlast[1]), .wvalid(m_axi_wvalid[1]), .wready(m_axi_wready[1]), .bresp(m_axi_bresp[1]), .bid(m_axi_bid[1]), .bvalid(m_axi_bvalid[1]), .bready(m_axi_bready[1]));
    axi_test_memory mem2(.clk(clk),.resetn(resetn),.fault(fault2),.araddr(m_axi_araddr[2]), .arlen(m_axi_arlen[2]), .arsize(m_axi_arsize[2]), .arburst(m_axi_arburst[2]), .arid(m_axi_arid[2]), .arcache(m_axi_arcache[2]), .arprot(m_axi_arprot[2]), .arlock(m_axi_arlock[2]), .arqos(m_axi_arqos[2]), .arvalid(m_axi_arvalid[2]), .arready(m_axi_arready[2]), .rdata(m_axi_rdata[2]), .rresp(m_axi_rresp[2]), .rid(m_axi_rid[2]), .rlast(m_axi_rlast[2]), .rvalid(m_axi_rvalid[2]), .rready(m_axi_rready[2]), .awaddr(m_axi_awaddr[2]), .awlen(m_axi_awlen[2]), .awsize(m_axi_awsize[2]), .awburst(m_axi_awburst[2]), .awid(m_axi_awid[2]), .awcache(m_axi_awcache[2]), .awprot(m_axi_awprot[2]), .awlock(m_axi_awlock[2]), .awqos(m_axi_awqos[2]), .awvalid(m_axi_awvalid[2]), .awready(m_axi_awready[2]), .wdata(m_axi_wdata[2]), .wstrb(m_axi_wstrb[2]), .wlast(m_axi_wlast[2]), .wvalid(m_axi_wvalid[2]), .wready(m_axi_wready[2]), .bresp(m_axi_bresp[2]), .bid(m_axi_bid[2]), .bvalid(m_axi_bvalid[2]), .bready(m_axi_bready[2]));
    axi_test_memory mem3(.clk(clk),.resetn(resetn),.fault(fault3),.araddr(m_axi_araddr[3]), .arlen(m_axi_arlen[3]), .arsize(m_axi_arsize[3]), .arburst(m_axi_arburst[3]), .arid(m_axi_arid[3]), .arcache(m_axi_arcache[3]), .arprot(m_axi_arprot[3]), .arlock(m_axi_arlock[3]), .arqos(m_axi_arqos[3]), .arvalid(m_axi_arvalid[3]), .arready(m_axi_arready[3]), .rdata(m_axi_rdata[3]), .rresp(m_axi_rresp[3]), .rid(m_axi_rid[3]), .rlast(m_axi_rlast[3]), .rvalid(m_axi_rvalid[3]), .rready(m_axi_rready[3]), .awaddr(m_axi_awaddr[3]), .awlen(m_axi_awlen[3]), .awsize(m_axi_awsize[3]), .awburst(m_axi_awburst[3]), .awid(m_axi_awid[3]), .awcache(m_axi_awcache[3]), .awprot(m_axi_awprot[3]), .awlock(m_axi_awlock[3]), .awqos(m_axi_awqos[3]), .awvalid(m_axi_awvalid[3]), .awready(m_axi_awready[3]), .wdata(m_axi_wdata[3]), .wstrb(m_axi_wstrb[3]), .wlast(m_axi_wlast[3]), .wvalid(m_axi_wvalid[3]), .wready(m_axi_wready[3]), .bresp(m_axi_bresp[3]), .bid(m_axi_bid[3]), .bvalid(m_axi_bvalid[3]), .bready(m_axi_bready[3]));
    // Keep result storage distinct from aliased first/last model scale beats.
    localparam logic [39:0] ACT=40'h800000ff0, WEIGHT=40'h800010ff0, RESULT=40'h800060ff0;
    localparam logic [39:0] SCALE=40'h800070ff0;
    logic [31:0] expected[0:127];
    integer cf,af,wf,rf,sf,cases,cols,rows,core_errors,activation_fault,weight_fault,checked=0,mode=0,bf16_mode=0,shift,scale,output_error,bf16_input;
    logic [31:0] integer_expected,scaled_expected;
    integer tick=0;
    logic [127:0] beat;
    always @(posedge clk) begin
        tick++;
        if (tick>1000000) $fatal(1,"DMA simulation timeout");
    end
    function integer left_rows();
        integer lanes;
        lanes=bf16_mode ? 8 : 4;
        return PORTS==2 ? (rows>lanes ? ((rows/2+lanes-1)/lanes)*lanes : rows) : ((rows+lanes*PORTS-1)/(lanes*PORTS))*lanes;
    endfunction
    function integer partitions();
        return PORTS==2 ? (rows>(bf16_mode ? 8 : 4) ? 2 : 1) : (rows+left_rows()-1)/left_rows();
    endfunction
    function [127:0] peer_beat(input integer peer,index);
        case(peer)
            0: return mem0.memory[index];
            1: return mem1.memory[index];
            2: return mem2.memory[index];
            3: return mem3.memory[index];
        endcase
        return 'x;
    endfunction
    function integer owner(input integer byte_offset);
        integer peer;
        peer=byte_offset/(left_rows()*(bf16_mode ? 2 : 4));
        return peer>=partitions() ? partitions()-1 : peer;
    endfunction
    function [127:0] output_beat(input integer byte_offset);
        return peer_beat(owner(byte_offset),((RESULT+byte_offset)>>4)&32767);
    endfunction
    logic [127:0] observed;
    integer concurrent_reads=0;
    always @(posedge clk) if(resetn && m_axi_rvalid[0] && m_axi_rready[0] && m_axi_rvalid[1] && m_axi_rready[1] &&
        (PORTS==2 || (m_axi_rvalid[2] && m_axi_rready[2] && m_axi_rvalid[3] && m_axi_rready[3])))
        concurrent_reads++;
    task automatic launch;
        @(negedge clk); #1;
        if (!cmd_ready) $fatal(1,"DMA not ready");
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish(input [8:0] expected_error);
        wait(done); @(negedge clk); #1;
        if (errors!==expected_error || busy || mem0.rc || mem0.wc || mem0.bc || mem1.rc || mem1.wc || mem1.bc || mem2.rc || mem2.wc || mem2.bc || mem3.rc || mem3.wc || mem3.bc)
            $fatal(1,"DMA did not drain/error mismatch: got %h expected %h",errors,expected_error);
        if (!expected_error[0]) begin
            if (read_beats!=(SHARED_QUANT && bf16_input ? 1 : partitions())*(cols*((mode||bf16_input)+1)/16)+partitions()*resident_scale+weight_beats(cols,rows) || write_beats!=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4))
                $fatal(1,"DMA beat counters wrong");
            for (int row=0;row<rows;row++) begin
                observed=output_beat(row*(bf16_mode ? 2 : 4));
                if (bf16_mode) begin
                    if (observed[(row%8)*16 +: 16]!==expected[row][15:0])
                        $fatal(1,"DMA BF16 result mismatch at row %0d",row);
                end else if (observed[(row%4)*32 +: 32]!==expected[row])
                    $fatal(1,"DMA result mismatch at row %0d",row);
            end
            for (int byte_index=rows*(bf16_mode ? 2 : 4);byte_index<write_beats*16;byte_index++) begin
                observed=output_beat(byte_index);
                if (observed[(byte_index%16)*8 +: 8]!==0)
                    $fatal(1,"DMA final beat not zero padded");
            end
            for(integer i=0;i<write_beats;i++)
                for(integer peer=0;peer<4;peer++)
                    if(peer!=owner(i*16) && peer_beat(peer,((RESULT+i*16)>>4)&32767)!=='1)
                        $fatal(1,"Child crossed partition");
            for(integer peer=0;peer<4;peer++)
                if(peer_beat(peer,((RESULT-16)>>4)&32767)!=='1 || peer_beat(peer,((RESULT+write_beats*16)>>4)&32767)!=='1)
                    $fatal(1,"DMA write damaged canary");
        end else if (read_beats || write_beats || cycles<1)
            $fatal(1,"Invalid DMA validation must issue no traffic and consume validation cycles");
        repeat(4) @(negedge clk); #1;
        if (!done) $fatal(1,"DMA done not sticky");
        ack=1; @(negedge clk); #1; ack=0;
        if (done) $fatal(1,"DMA ack failed");
        $display("PROFILE command=%0d rows=%0d cols=%0d cycles=%0d reads=%0d writes=%0d errors=%0h",checked,rows,cols,cycles,read_beats,write_beats,errors);
        checked++;
    endtask
    task automatic defaults;
        for(integer i=-1;i<=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4);i++) begin
            mem0.memory[((RESULT+i*16)>>4)&32767]='1;
            mem1.memory[((RESULT+i*16)>>4)&32767]='1; mem2.memory[((RESULT+i*16)>>4)&32767]='1; mem3.memory[((RESULT+i*16)>>4)&32767]='1;
        end
        cmd_activation_addr=ACT; cmd_weight_addr=WEIGHT; cmd_result_addr=RESULT;
        cmd_cols=cols; cmd_rows=rows; cmd_int16=mode;
        cmd_bf16_output=bf16_mode; cmd_shift=bf16_input ? 9'sd113 : shift; cmd_weight_scale=scale; cmd_bf16_input=bf16_input;
        cmd_scale_from_ddr=resident_scale; cmd_scale_addr=SCALE;
        if(resident_scale) begin
            cmd_weight_scale=16'h7fc1; // Must be ignored in favor of resident DDR.
            begin mem0.memory[(SCALE>>4)&32767]='1; mem1.memory[(SCALE>>4)&32767]='1; mem2.memory[(SCALE>>4)&32767]='1; mem3.memory[(SCALE>>4)&32767]='1; end
            begin mem0.memory[(SCALE>>4)&32767][15:0]=scale; mem1.memory[(SCALE>>4)&32767][15:0]=scale; mem2.memory[(SCALE>>4)&32767][15:0]=scale; mem3.memory[(SCALE>>4)&32767][15:0]=scale; end
        end
    endtask
    initial begin
        mem1.rng=32'h9e3779b9; mem2.rng=32'h12345678; mem3.rng=32'habcdef01;
        if (!$value$plusargs("CASES=%d",cases)) $fatal(1,"Missing cases");
        cf=$fopen("matvec_cases.txt","r"); af=$fopen("matvec_activations.hex","r");
        wf=$fopen("matvec_weights.hex","r"); rf=$fopen("matvec_results.hex","r"); sf=$fopen("matvec_scaled.hex","r");
        if (!cf || !af || !wf || !rf || !sf) $fatal(1,"Missing vectors");
        repeat(3) @(negedge clk); #1; resetn=1;
        for (int c=0;c<cases;c++) begin
            if ($fscanf(cf,"%d %d %d %d %d %d %d %d %d %d %d",cols,rows,core_errors,activation_fault,weight_fault,mode,bf16_mode,shift,scale,output_error,bf16_input)!=11)
                $fatal(1,"Missing case");
            for (int i=0;i<(cols*((mode||bf16_input)+1)/16);i++) begin
                if ($fscanf(af,"%h",beat)!=1) $fatal(1,"Missing vector");
                begin mem0.memory[((ACT+i*16)>>4)&32767]=beat; mem1.memory[((ACT+i*16)>>4)&32767]=beat; mem2.memory[((ACT+i*16)>>4)&32767]=beat; mem3.memory[((ACT+i*16)>>4)&32767]=beat; end
            end
            for (int i=0;i<weight_beats(cols,rows);i++) begin
                if ($fscanf(wf,"%h",beat)!=1) $fatal(1,"Missing matrix");
                begin mem0.memory[((WEIGHT+i*16)>>4)&32767]=beat; mem1.memory[((WEIGHT+i*16)>>4)&32767]=beat; mem2.memory[((WEIGHT+i*16)>>4)&32767]=beat; mem3.memory[((WEIGHT+i*16)>>4)&32767]=beat; end
            end
            for (int i=0;i<rows;i++) begin
                if ($fscanf(rf,"%h",integer_expected)!=1 || $fscanf(sf,"%h",scaled_expected)!=1) $fatal(1,"Missing answer");
                expected[i]=bf16_mode ? scaled_expected : integer_expected;
            end
            for (int i=-1;i<=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4);i++) begin mem0.memory[((RESULT+i*16)>>4)&32767]='1; mem1.memory[((RESULT+i*16)>>4)&32767]='1; mem2.memory[((RESULT+i*16)>>4)&32767]='1; mem3.memory[((RESULT+i*16)>>4)&32767]='1; end
            defaults(); launch();
            // Changing the configuration after acceptance cannot alter this command.
            cmd_cols=0; cmd_rows=0; cmd_weight_addr=0; cmd_result_addr=0; cmd_int16=!mode; cmd_bf16_output=!bf16_mode; cmd_bf16_input=!bf16_input; cmd_shift=0; cmd_weight_scale=0;
            finish(((core_errors&8)<<3)|output_error); // Stream-last corruption belongs to the core-only test.
            if(bf16_mode) begin
                resident_scale=1;
                for(int i=-1;i<=(rows+7)/8;i++) begin mem0.memory[((RESULT+i*16)>>4)&32767]='1; mem1.memory[((RESULT+i*16)>>4)&32767]='1; mem2.memory[((RESULT+i*16)>>4)&32767]='1; mem3.memory[((RESULT+i*16)>>4)&32767]='1; end
                defaults(); launch();
                cmd_scale_from_ddr=0; cmd_scale_addr=0; cmd_weight_scale=0;
                finish(((core_errors&8)<<3)|output_error);
                resident_scale=0;
            end
        end
        // Shared preparation precedes scale checks; failed lanes never read weights or write outputs.
        resident_scale=1;
        // A bad scale cancels only its own partition; the healthy peer drains.
        for(integer target=0;target<PORTS;target++) begin
            integer healthy_rows,expected_reads;
            if(partitions()!=PORTS) $fatal(1,"Scale fault test needs every partition");
            fault_target=target; fault=1; defaults(); launch();
            wait(done); @(negedge clk); #1;
            healthy_rows=rows-(target==partitions()-1 ? rows-target*left_rows() : left_rows());
            expected_reads=partitions()+(SHARED_QUANT && bf16_input ? 1 : partitions()-1)*cols*2/16+weight_beats(cols,healthy_rows);
            if(errors!=2 || busy || read_beats!=expected_reads || write_beats!=(healthy_rows+7)/8 ||
               mem0.rc || mem0.wc || mem0.bc || mem1.rc || mem1.wc || mem1.bc || mem2.rc || mem2.wc || mem2.bc || mem3.rc || mem3.wc || mem3.bc)
                $fatal(1,"One failed scale did not drain healthy peer");
            for(integer row=0;row<rows;row++) begin
                observed=output_beat(row*2);
                if(owner(row*2)==target) begin
                    if(observed[(row%8)*16+:16]!==16'hffff) $fatal(1,"Failed scale child wrote result");
                end else if(observed[(row%8)*16+:16]!==expected[row][15:0])
                    $fatal(1,"Healthy peer result differs after scale fault");
            end
            checked++;
            fault=0; defaults(); launch(); finish(0);
        end
        fault_target=-1;
        for(int f=1;f<=3;f+=2) begin
            integer before_ar,before_aw;
            defaults();
            for(int i=-1;i<=(rows+7)/8;i++) begin mem0.memory[((RESULT+i*16)>>4)&32767]='1; mem1.memory[((RESULT+i*16)>>4)&32767]='1; mem2.memory[((RESULT+i*16)>>4)&32767]='1; mem3.memory[((RESULT+i*16)>>4)&32767]='1; end
            before_ar=(mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar); before_aw=(mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw);
            fault=f; launch(); wait(done); @(negedge clk); #1;
            if(errors!=2 || busy || read_beats!=partitions()+(SHARED_QUANT && bf16_input ? cols*2/16 : 0) || write_beats || !cycles ||
               mem0.rc || mem0.wc || mem0.bc || mem1.rc || mem1.wc || mem1.bc || mem2.rc || mem2.wc || mem2.bc || mem3.rc || mem3.wc || mem3.bc || (mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar)!=before_ar+partitions()+(SHARED_QUANT && bf16_input ? 1+(cols*2/16-1+15)/16 : 0) || (mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw)!=before_aw)
                $fatal(1,"Failed scale drain: errors=%h busy=%b reads=%0d writes=%0d queues=%0d/%0d/%0d/%0d AR delta=%0d expected=%0d AW delta=%0d",errors,busy,read_beats,write_beats,mem0.rc,mem1.rc,mem2.rc,mem3.rc,(mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar)-before_ar,partitions()+(SHARED_QUANT && bf16_input ? 1+(cols*2/16-1+15)/16 : 0),(mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw)-before_aw);
            for(int i=-1;i<=(rows+7)/8;i++)
                for(integer peer=0;peer<4;peer++) if(peer_beat(peer,((RESULT+i*16)>>4)&32767)!=='1) $fatal(1,"Failed scale read changed output");
            checked++;
            // No ACK before retry: the new command must clear the old failure.
            fault=0; defaults(); launch(); finish(0);
        end
        begin
            integer before_ar,before_aw;
            before_ar=(mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar); before_aw=(mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw);
            for(int i=0;i<8;i++) begin
                defaults();
                case(i)
                    0: cmd_bf16_output=0;
                    1: cmd_scale_addr=SCALE+2;
                    2: cmd_scale_addr=40'h7fffffff0;
                    3: cmd_scale_addr=40'h800000000+bitnet_model_pkg::MODEL_BYTES;
                    4: cmd_scale_addr=40'h87ffffff0;
                    5: cmd_scale_addr=40'hfffffffff0;
                    6: cmd_result_addr=SCALE;
                    7: begin cmd_result_addr=SCALE-16; cmd_rows=9; end
                endcase
                launch(); finish(1);
            end
            if((mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar)!=before_ar || (mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw)!=before_aw)
                $fatal(1,"Invalid resident scalar descriptor issued DMA");
        end
        // The first and final aligned model beats are legal scale sources.
        for(int edge_case=0;edge_case<2;edge_case++) begin
            defaults(); cmd_scale_addr=edge_case ? 40'h800000000+bitnet_model_pkg::MODEL_BYTES-16 : 40'h800000000;
            begin mem0.memory[(cmd_scale_addr>>4)&32767]='1; mem1.memory[(cmd_scale_addr>>4)&32767]='1; mem2.memory[(cmd_scale_addr>>4)&32767]='1; mem3.memory[(cmd_scale_addr>>4)&32767]='1; end
            begin mem0.memory[(cmd_scale_addr>>4)&32767][15:0]=scale; mem1.memory[(cmd_scale_addr>>4)&32767][15:0]=scale; mem2.memory[(cmd_scale_addr>>4)&32767][15:0]=scale; mem3.memory[(cmd_scale_addr>>4)&32767][15:0]=scale; end
            launch(); finish(0);
        end
        defaults(); launch(); wait(dut.lane[0].dma.state==dut.lane[0].dma.SCALE_READ && mem0.rc>0);
        @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        defaults(); launch(); finish(0);
        resident_scale=0;
        defaults(); cmd_scale_addr='1; launch(); finish(0); // Disabled address is ignored.
        // Reload the last matrix with AXI read and write response errors. Data
        // still reaches its destination, but the completed result is invalid.
        for (int f=1;f<=2;f++) begin
            fault=f; defaults(); launch(); finish(f==1 ? 2 : 4);
        end
        // One response path fails while its peer must still finish and drain.
        for(integer target=0;target<PORTS;target++) begin
            fault_target=target;
            for(integer f=1;f<=2;f++) begin
                fault=f; defaults(); launch(); finish(f==1 ? 2 : 4);
            end
        end
        fault_target=-1;
        fault_target=4; defaults(); launch(); finish(6);
        fault_target=-1;
        fault=0;
        begin
            integer before_ar,before_aw;
            before_ar=(mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar); before_aw=(mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw);
            for (int i=0;i<10;i++) begin
                defaults();
                case(i)
                    0: cmd_cols=65;
                    1: cmd_rows=0;
                    2: cmd_activation_addr=40'h7fffffff0;
                    3: cmd_weight_addr=40'h87ffffff0;
                    4: begin cmd_result_addr=40'h87ffffff0; cmd_rows=9; end
                    5: cmd_result_addr=ACT;
                    6: cmd_result_addr=WEIGHT;
                    7: cmd_weight_addr=WEIGHT+1;
                    // int16 has twice the activation span. These would be legal in int8 mode.
                    8: begin cmd_int16=1; cmd_activation_addr=40'h880000000-cols; end
                    9: begin cmd_int16=1; cmd_result_addr=ACT+cols; end
                endcase
                launch(); finish(1);
            end
            if ((mem0.accepted_ar+mem1.accepted_ar+mem2.accepted_ar+mem3.accepted_ar)!=before_ar || (mem0.accepted_aw+mem1.accepted_aw+mem2.accepted_aw+mem3.accepted_aw)!=before_aw) $fatal(1,"Rejected command touched AXI");
        end
        // Both memory queues and accelerator reset together while requests exist.
        defaults(); launch(); repeat(6) @(negedge clk); #1;
        if (!busy) $fatal(1,"Reset case never started");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (busy || done || errors || m_axi_arvalid[0] || m_axi_awvalid[0] || m_axi_wvalid[0] || m_axi_arvalid[1] || m_axi_awvalid[1] || m_axi_wvalid[1] || m_axi_arvalid[2] || m_axi_awvalid[2] || m_axi_wvalid[2] || m_axi_arvalid[3] || m_axi_awvalid[3] || m_axi_wvalid[3]) $fatal(1,"DMA reset failed");
        resetn=1;
        defaults(); launch(); finish(0);
        defaults(); launch(); wait(dut.lane[0].dma.state==dut.lane[0].dma.QUANTIZE); repeat(20) @(negedge clk); #1;
        resetn=0; repeat(3) @(negedge clk); #1; resetn=1;
        defaults(); launch(); finish(0);
        if(!concurrent_reads) $fatal(1,"No simultaneous accepted reads");
        $display("Concurrent read cycles: %0d",concurrent_reads);
        $display("PASS: %0d multiport DMA commands, CPU-reference row sums, padding, canaries, bounds, errors and reset",checked);
        $finish;
    end
endmodule
