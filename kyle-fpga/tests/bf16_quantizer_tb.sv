`timescale 1ns / 1ps
module bf16_quantizer_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,busy,done;
    logic [15:0] cmd_cols=0;
    logic [2:0] errors;
    logic [127:0] in_data=0,out_data;
    logic in_valid=0,in_last=0,in_ready,out_valid,out_last,out_ready=0;
    logic signed [8:0] out_shift;
    bf16_quantizer dut(.*);
    logic [127:0] inputs[0:863],expected[0:863];
    integer count,cf,af,rf,cols,shift,want_error,last_fault;
    integer ai=0,ri=0,cycles=0;
    logic active=0,source_fire=0,stalled=0,block_output=0;
    logic [137:0] held;
    logic [31:0] rng=32'h02606912;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=!block_output && rng[3:0]<9;
            if (!in_valid || source_fire) begin
                in_valid=active && ai<cols/8 && rng[7:4]<12;
                if (ai<cols/8) in_data=inputs[ai];
                in_last=ai==cols/8-1;
                if (last_fault && ai==2) in_last=!in_last;
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>1000000) $fatal(1,"Vector quantizer timeout");
        if (!resetn) begin source_fire=0; stalled=0; end
        else begin
            if (stalled && (!out_valid || {out_shift,out_last,out_data}!==held)) $fatal(1,"Vector output changed under stall");
            stalled=out_valid&&!out_ready; held={out_shift,out_last,out_data};
            source_fire=in_valid&&in_ready;
            if (source_fire) ai++;
            if (out_valid&&out_ready) begin
                if (!active || ri>=cols/8 || out_data!==expected[ri] || out_last!==(ri==cols/8-1) || $signed(out_shift)!=shift)
                    $fatal(1,"Vector output mismatch beat %0d shift=%0d expected=%0d",ri,out_shift,shift);
                ri++;
            end
        end
    end
    task automatic start(input [15:0] columns);
        @(negedge clk); #1;
        if (!cmd_ready) $fatal(1,"Quantizer command not ready");
        cmd_cols=columns; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_cols=0;
    endtask
    task automatic finish;
        wait(done); @(negedge clk); #1; active=0;
        if (busy || errors!==3'(want_error) || ri!=cols/8 || ai!=cols/8) $fatal(1,"Vector completion mismatch");
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count)) $fatal(1,"Missing cases");
        cf=$fopen("quant_cases.txt","r"); af=$fopen("quant_input.hex","r"); rf=$fopen("quant_expected.hex","r");
        if (!cf || !af || !rf) $fatal(1,"Missing vectors");
        repeat(3) @(negedge clk); #1; resetn=1;
        start(0); if (!done || busy || errors!=1) $fatal(1,"Zero dimensions accepted");
        start(65); if (!done || busy || errors!=1) $fatal(1,"Unaligned dimensions accepted");
        start(6976); if (!done || busy || errors!=1) $fatal(1,"Oversized dimensions accepted");
        for (int c=0;c<count;c++) begin
            if ($fscanf(cf,"%d %d %d %d",cols,shift,want_error,last_fault)!=4) $fatal(1,"Missing descriptor");
            for (int i=0;i<cols/8;i++)
                if ($fscanf(af,"%h",inputs[i])!=1 || $fscanf(rf,"%h",expected[i])!=1) $fatal(1,"Missing payload");
            ai=0; ri=0; start(cols); active=1; finish();
        end
        cols=64; shift=-14; want_error=0; last_fault=0;
        for (int i=0;i<8;i++) begin inputs[i]={8{16'h3f80}}; expected[i]={8{16'h4000}}; end
        for (int phase=0;phase<2;phase++) begin
            ai=0; ri=0; block_output=1; start(cols); active=1;
            if (phase==0) wait(ai==2); else wait(out_valid);
            @(negedge clk); #1; resetn=0; active=0;
            repeat(3) @(negedge clk); #1;
            if (busy || done || out_valid || errors) $fatal(1,"Vector reset failed");
            resetn=1; block_output=0; ai=0; ri=0; start(cols); active=1; finish();
        end
        $display("PASS: %0d BF16 vectors, invalid dimensions, stalls and reset during load/output",count);
        $finish;
    end
endmodule
