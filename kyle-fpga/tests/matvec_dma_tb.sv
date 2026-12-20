`timescale 1ns / 1ps
module matvec_dma_tb #(parameter RADIX3=0, EXTERNAL_QUANT=0);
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
    logic [39:0] m_axi_araddr;
    logic [7:0] m_axi_arlen;
    logic [2:0] m_axi_arsize;
    logic [1:0] m_axi_arburst;
    logic [5:0] m_axi_arid;
    logic [3:0] m_axi_arcache;
    logic [2:0] m_axi_arprot;
    logic m_axi_arlock;
    logic [3:0] m_axi_arqos;
    logic m_axi_arvalid;
    logic m_axi_arready;
    logic [127:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    logic [5:0] m_axi_rid;
    logic m_axi_rlast, m_axi_rvalid;
    logic m_axi_rready;
    logic [39:0] m_axi_awaddr;
    logic [7:0] m_axi_awlen;
    logic [2:0] m_axi_awsize;
    logic [1:0] m_axi_awburst;
    logic [5:0] m_axi_awid;
    logic [3:0] m_axi_awcache;
    logic [2:0] m_axi_awprot;
    logic m_axi_awlock;
    logic [3:0] m_axi_awqos;
    logic m_axi_awvalid;
    logic m_axi_awready;
    logic [127:0] m_axi_wdata;
    logic [15:0] m_axi_wstrb;
    logic m_axi_wlast, m_axi_wvalid;
    logic m_axi_wready;
    logic [1:0] m_axi_bresp;
    logic [5:0] m_axi_bid;
    logic m_axi_bvalid;
    logic m_axi_bready;
    logic [127:0] external_data,external_words[864];
    logic external_valid,external_last,external_ready;
    logic signed [8:0] external_shift;
    logic [2:0] external_errors;
    integer external_index=0,external_file;
    logic [1:0] fault=0;
    matvec_dma #(.RADIX3(RADIX3),.EXTERNAL_QUANT(EXTERNAL_QUANT)) dut(.*);
    function integer weight_beats(input integer columns,row_count);
        return row_count*(RADIX3 ? (columns+79)/80 : columns/64);
    endfunction
    function automatic [15:0] bf16_uint(input integer value);
        logic [7:0] exponent;
        logic [6:0] fraction;
        if (value==0) return 16'd0;
        for (int bit_index=5;bit_index>=0;bit_index--) begin
            if (value[bit_index]) begin
                exponent=8'(127+bit_index);
                fraction=7'(value << (7-bit_index));
                return {1'b0,exponent,fraction};
            end
        end
        return 16'd0;
    endfunction
    axi_test_memory mem(.clk(clk),.resetn(resetn),.fault(fault),.araddr(m_axi_araddr), .arlen(m_axi_arlen), .arsize(m_axi_arsize), .arburst(m_axi_arburst), .arid(m_axi_arid), .arcache(m_axi_arcache), .arprot(m_axi_arprot), .arlock(m_axi_arlock), .arqos(m_axi_arqos), .arvalid(m_axi_arvalid), .arready(m_axi_arready), .rdata(m_axi_rdata), .rresp(m_axi_rresp), .rid(m_axi_rid), .rlast(m_axi_rlast), .rvalid(m_axi_rvalid), .rready(m_axi_rready), .awaddr(m_axi_awaddr), .awlen(m_axi_awlen), .awsize(m_axi_awsize), .awburst(m_axi_awburst), .awid(m_axi_awid), .awcache(m_axi_awcache), .awprot(m_axi_awprot), .awlock(m_axi_awlock), .awqos(m_axi_awqos), .awvalid(m_axi_awvalid), .awready(m_axi_awready), .wdata(m_axi_wdata), .wstrb(m_axi_wstrb), .wlast(m_axi_wlast), .wvalid(m_axi_wvalid), .wready(m_axi_wready), .bresp(m_axi_bresp), .bid(m_axi_bid), .bvalid(m_axi_bvalid), .bready(m_axi_bready));
    localparam logic [39:0] ACT=40'h800000ff0, WEIGHT=40'h800010ff0, RESULT=40'h800060ff0;
    localparam logic [39:0] SCALE=40'h800070ff0;
    logic [31:0] expected[0:127];
    integer cf,af,wf,rf,sf,cases,cols,rows,core_errors,activation_fault,weight_fault,checked=0,mode=0,bf16_mode=0,shift,scale,output_error,bf16_input;
    assign external_data=external_words[external_index<864 ? external_index : 0];
    assign external_valid=EXTERNAL_QUANT && bf16_input && external_index<cols/8;
    assign external_last=external_index==cols/8-1;
    assign external_shift=9'(shift);
    assign external_errors=(output_error & 256) ? 3'd4 : 3'd0;
    always @(posedge clk) if(resetn && external_valid && external_ready) external_index++;
    logic [31:0] integer_expected,scaled_expected;
    integer tick=0;
    integer core_fifo_simultaneous=0;
    logic [127:0] beat;
    always @(posedge clk) begin
        tick++;
        if (tick>1000000) $fatal(1,"DMA simulation timeout");
        if (resetn && dut.core_result_count==1 && dut.core_result_push && dut.core_result_pop)
            core_fifo_simultaneous++;
    end
    task automatic launch;
        @(negedge clk); #1;
        if (!cmd_ready) $fatal(1,"DMA not ready");
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish(input [8:0] expected_error);
        wait(done); @(negedge clk); #1;
        if (errors!==expected_error || busy || mem.rc || mem.wc || mem.bc)
            $fatal(1,"DMA did not drain/error mismatch: got %h expected %h",errors,expected_error);
        if (dut.core_result_count!==0 || dut.core_result_push || dut.core_result_pop)
            $fatal(1,"Core result FIFO did not drain before command completion");
        if (dut.weight_fifo_count!==0 || dut.weight_fifo_push || dut.weight_fifo_pop)
            $fatal(1,"Weight FIFO did not drain before command completion");
        if (!expected_error[0]) begin
            if (read_beats!=(EXTERNAL_QUANT && bf16_input ? 0 : cols*((mode||bf16_input)+1)/16)+weight_beats(cols,rows)+resident_scale || write_beats!=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4))
                $fatal(1,"DMA beat counters wrong");
            for (int row=0;row<rows;row++) begin
                if (bf16_mode) begin
                    if (mem.memory[((RESULT+row*2)>>4)&32767][(row%8)*16 +: 16]!==expected[row][15:0])
                        $fatal(1,"DMA BF16 result mismatch at row %0d",row);
                end else if (mem.memory[((RESULT+row*4)>>4)&32767][(row%4)*32 +: 32]!==expected[row])
                    $fatal(1,"DMA result mismatch at row %0d",row);
            end
            for (int byte_index=rows*(bf16_mode ? 2 : 4);byte_index<write_beats*16;byte_index++)
                if (mem.memory[((RESULT+byte_index)>>4)&32767][(byte_index%16)*8 +: 8]!==0)
                    $fatal(1,"DMA final beat not zero padded");
            if (mem.memory[((RESULT-16)>>4)&32767]!=='1 || mem.memory[((RESULT+write_beats*16)>>4)&32767]!=='1)
                $fatal(1,"DMA write damaged canary");
        // Descriptor validation is intentionally staged before dispatch, so
        // validation cycles are counted even when an invalid command issues
        // no memory traffic. The invalid-descriptor batches below also check
        // the memory model's accepted AR/AW totals remain unchanged.
        end else if (read_beats || write_beats || cycles!=5)
            $fatal(1,"Invalid DMA AXI/validation bound: reads=%0d writes=%0d cycles=%0d",
                   read_beats,write_beats,cycles);
        repeat(4) @(negedge clk); #1;
        if (!done) $fatal(1,"DMA done not sticky");
        ack=1; @(negedge clk); #1; ack=0;
        if (done) $fatal(1,"DMA ack failed");
        $display("PROFILE command=%0d rows=%0d cols=%0d cycles=%0d reads=%0d writes=%0d errors=%0h",checked,rows,cols,cycles,read_beats,write_beats,errors);
        checked++;
    endtask
    task automatic defaults;
        external_index=0;
        cmd_activation_addr=ACT; cmd_weight_addr=WEIGHT; cmd_result_addr=RESULT;
        cmd_cols=cols; cmd_rows=rows; cmd_int16=mode;
        cmd_bf16_output=bf16_mode; cmd_shift=bf16_input ? 9'sd113 : shift; cmd_weight_scale=scale; cmd_bf16_input=bf16_input;
        cmd_scale_from_ddr=resident_scale; cmd_scale_addr=SCALE;
        if(resident_scale) begin
            cmd_weight_scale=16'h7fc1; // Must be ignored in favor of resident DDR.
            mem.memory[(SCALE>>4)&32767]='1;
            mem.memory[(SCALE>>4)&32767][15:0]=scale;
        end
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",cases)) $fatal(1,"Missing cases");
        cf=$fopen("matvec_cases.txt","r"); af=$fopen("matvec_activations.hex","r");
        wf=$fopen("matvec_weights.hex","r"); rf=$fopen("matvec_results.hex","r"); sf=$fopen("matvec_scaled.hex","r");
        external_file=$fopen("matvec_core_activations.hex","r");
        if (!external_file) $fatal(1,"Missing external coefficients");
        if (!cf || !af || !wf || !rf || !sf) $fatal(1,"Missing vectors");
        repeat(3) @(negedge clk); #1; resetn=1;
        for (int c=0;c<cases;c++) begin
            if ($fscanf(cf,"%d %d %d %d %d %d %d %d %d %d %d",cols,rows,core_errors,activation_fault,weight_fault,mode,bf16_mode,shift,scale,output_error,bf16_input)!=11)
                $fatal(1,"Missing case");
            for (int i=0;i<(cols*((mode||bf16_input)+1)/16);i++) begin
                if ($fscanf(af,"%h",beat)!=1) $fatal(1,"Missing vector");
                mem.memory[((ACT+i*16)>>4)&32767]=beat;
            end
            for (int i=0;i<cols*((mode||bf16_input)+1)/16;i++)
                if($fscanf(external_file,"%h",external_words[i])!=1) $fatal(1,"Missing external coefficients");
            for (int i=0;i<weight_beats(cols,rows);i++) begin
                if ($fscanf(wf,"%h",beat)!=1) $fatal(1,"Missing matrix");
                mem.memory[((WEIGHT+i*16)>>4)&32767]=beat;
            end
            for (int i=0;i<rows;i++) begin
                if ($fscanf(rf,"%h",integer_expected)!=1 || $fscanf(sf,"%h",scaled_expected)!=1) $fatal(1,"Missing answer");
                expected[i]=bf16_mode ? scaled_expected : integer_expected;
            end
            for (int i=-1;i<=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4);i++) mem.memory[((RESULT+i*16)>>4)&32767]='1;
            defaults(); launch();
            // Changing the configuration after acceptance cannot alter this command.
            cmd_cols=0; cmd_rows=0; cmd_weight_addr=0; cmd_result_addr=0; cmd_int16=!mode; cmd_bf16_output=!bf16_mode; cmd_bf16_input=!bf16_input; cmd_shift=0; cmd_weight_scale=0;
            finish(((core_errors&8)<<3)|output_error); // Stream-last corruption belongs to the core-only test.
            if(bf16_mode) begin
                resident_scale=1;
                for(int i=-1;i<=(rows+7)/8;i++) mem.memory[((RESULT+i*16)>>4)&32767]='1;
                defaults(); launch();
                cmd_scale_from_ddr=0; cmd_scale_addr=0; cmd_weight_scale=0;
                finish(((core_errors&8)<<3)|output_error);
                resident_scale=0;
            end
        end
        // Resident scale errors finish before any activation/weight/output DMA.
        resident_scale=1;
        for(int f=1;f<=3;f+=2) begin
            integer before_ar,before_aw;
            defaults();
            for(int i=-1;i<=(rows+7)/8;i++) mem.memory[((RESULT+i*16)>>4)&32767]='1;
            before_ar=mem.accepted_ar; before_aw=mem.accepted_aw;
            fault=f; launch(); wait(done); @(negedge clk); #1;
            if(errors!=2 || busy || read_beats!=1 || write_beats || !cycles ||
               mem.rc || mem.wc || mem.bc || mem.accepted_ar!=before_ar+1 || mem.accepted_aw!=before_aw)
                $fatal(1,"Failed scale read did not stop before projection DMA");
            for(int i=-1;i<=(rows+7)/8;i++)
                if(mem.memory[((RESULT+i*16)>>4)&32767]!=='1) $fatal(1,"Failed scale read changed output");
            checked++;
            // No ACK before retry: the new command must clear the old failure.
            fault=0; defaults(); launch(); finish(0);
        end
        begin
            integer before_ar,before_aw;
            before_ar=mem.accepted_ar; before_aw=mem.accepted_aw;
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
                launch();
                cmd_activation_addr=ACT; cmd_weight_addr=WEIGHT; cmd_result_addr=RESULT;
                cmd_cols=cols; cmd_rows=rows; cmd_int16=mode;
                finish(1);
            end
            if(mem.accepted_ar!=before_ar || mem.accepted_aw!=before_aw)
                $fatal(1,"Invalid resident scalar descriptor issued DMA");
        end
        // The first and final aligned model beats are legal scale sources.
        for(int edge_case=0;edge_case<2;edge_case++) begin
            defaults(); cmd_scale_addr=edge_case ? 40'h800000000+bitnet_model_pkg::MODEL_BYTES-16 : 40'h800000000;
            mem.memory[(cmd_scale_addr>>4)&32767]='1;
            mem.memory[(cmd_scale_addr>>4)&32767][15:0]=scale;
            launch(); finish(0);
        end
        defaults(); launch(); wait(dut.state==dut.SCALE_READ && mem.rc>0);
        @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        defaults(); launch(); finish(0);
        resident_scale=0;
        defaults(); cmd_scale_addr='1; launch(); finish(0); // Disabled address is ignored.
        // Reload the last matrix with AXI read and write response errors. Data
        // still reaches its destination, but the completed result is invalid.
        for (int f=1;f<=3;f++) begin
            fault=f; defaults(); launch(); finish(f==2 ? 4 : 2);
        end
        fault=0;
        begin
            integer before_ar,before_aw;
            before_ar=mem.accepted_ar; before_aw=mem.accepted_aw;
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
            if (mem.accepted_ar!=before_ar || mem.accepted_aw!=before_aw) $fatal(1,"Rejected command touched AXI");
        end
        // Reset with prepared descriptor predicates pending, then reuse.
        defaults(); launch(); wait(dut.state==dut.CHECK);
        @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || errors || m_axi_arvalid || m_axi_awvalid || m_axi_wvalid)
            $fatal(1,"DMA pending validation reset failed");
        resetn=1;
        defaults(); launch(); finish(0);
        // Both memory queues and accelerator reset together while requests exist.
        defaults(); launch(); repeat(6) @(negedge clk); #1;
        if (!busy) $fatal(1,"Reset case never started");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (busy || done || errors || m_axi_arvalid || m_axi_awvalid || m_axi_wvalid) $fatal(1,"DMA reset failed");
        resetn=1;
        defaults(); launch(); finish(0);
        defaults(); launch(); wait(dut.state==dut.WEIGHTS && dut.weight_fifo_count!=0);
        @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || dut.weight_fifo_count || dut.weight_buffer_valid)
            $fatal(1,"Weight FIFO reset failed with queued data");
        resetn=1;
        defaults(); launch(); finish(0);
        defaults(); launch(); wait(dut.state==dut.QUANTIZE); repeat(20) @(negedge clk); #1;
        resetn=0; repeat(3) @(negedge clk); #1; resetn=1;
        defaults(); launch(); finish(0);
        // Short rows can produce results faster than a stalled AXI writer can
        // retire packed beats. Fill both result FIFOs in each output mode, then
        // release the writer and check exact row order through the normal oracle.
        cols=64; rows=64; mode=0; bf16_input=0; shift=0; scale=16'h3f80;
        output_error=0; resident_scale=0; fault=0;
        beat=0;
        for (int lane=0;lane<6;lane++) beat[lane*8+:8]=8'(1<<lane);
        mem.memory[(ACT>>4)&32767]=beat;
        for (int i=1;i<4;i++) mem.memory[((ACT+i*16)>>4)&32767]=0;
        for (int row=0;row<rows;row++) begin
            // Six weighted lanes encode each row index exactly; all other
            // lanes, including radix-3 padding, decode to ternary zero.
            beat=RADIX3 ? {16{8'd121}} : {64{2'b01}};
            for (int lane=0;lane<6;lane++) begin
                if (row[lane]) begin
                    if (RADIX3) beat[(lane/5)*8+:8]=beat[(lane/5)*8+:8]+8'(3**(lane%5));
                    else beat[lane*2+:2]=2'd2;
                end
            end
            mem.memory[((WEIGHT+row*16)>>4)&32767]=beat;
        end
        for (int output_mode=0;output_mode<2;output_mode++) begin
            logic [32:0] stalled_payload;
            logic [128:0] stalled_weight;
            bf16_mode=output_mode;
            core_fifo_simultaneous=0;
            for (int i=0;i<rows;i++) expected[i]=bf16_mode ? {16'd0,bf16_uint(i)} : 32'(i);
            for (int i=-1;i<=(rows+(bf16_mode ? 7 : 3))/(bf16_mode ? 8 : 4);i++)
                mem.memory[((RESULT+i*16)>>4)&32767]='1;
            defaults();
            force m_axi_wready=1'b0;
            launch();
            for (int wait_cycles=0;wait_cycles<5000 && dut.core_result_count!=2;wait_cycles++)
                @(negedge clk);
            #1;
            if (dut.core_result_count!==2 || dut.result_ready!==0)
                $fatal(1,"Core result FIFO did not fill and stall the producer");
            stalled_payload={dut.buffered_last,dut.buffered_data};
            repeat(10) begin
                @(negedge clk); #1;
                if (dut.core_result_count!==2 || dut.result_ready!==0 ||
                    {dut.buffered_last,dut.buffered_data}!==stalled_payload)
                    $fatal(1,"Full core result FIFO changed its buffered payload under stall");
            end
            for (int wait_cycles=0;wait_cycles<5000 &&
                 !(dut.weight_fifo_count==2 && !dut.weight_ready);wait_cycles++) @(negedge clk);
            #1;
            if (dut.weight_fifo_count!==2 || dut.weight_ready || dut.rd_take)
                $fatal(1,"Weight FIFO did not fill and decouple reader from stalled core");
            stalled_weight={dut.weight_buffer_last,dut.weight_buffer_data};
            repeat(10) begin
                @(negedge clk); #1;
                if (dut.weight_fifo_count!==2 || dut.weight_ready || dut.rd_take ||
                    {dut.weight_buffer_last,dut.weight_buffer_data}!==stalled_weight)
                    $fatal(1,"Full weight FIFO changed its head under stall");
            end
            release m_axi_wready;
            finish(0);
            if (core_fifo_simultaneous==0)
                $fatal(1,"Core result FIFO never pushed and popped at occupancy one");
        end
        $display("PASS: %0d DMA commands, CPU-reference row sums, padding, canaries, bounds, errors and reset",checked);
        $finish;
    end
endmodule
