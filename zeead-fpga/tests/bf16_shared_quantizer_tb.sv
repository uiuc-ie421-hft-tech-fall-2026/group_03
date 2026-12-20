`timescale 1ns / 1ps
module bf16_shared_quantizer_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,busy,done;
    logic [15:0] cmd_cols=0;
    logic [2:0] errors;
    logic [127:0] in_data=0,out_data;
    logic in_valid=0,in_last=0,in_ready,out_last;
    logic [3:0] out_valid,out_ready=0,cmd_enable=15,cancel_mask=0,cancel_test=0;
    logic signed [8:0] out_shift;
    bf16_shared_quantizer dut(.*);
    logic [127:0] inputs[0:863],expected[0:863];
    integer count,cf,af,rf,cols,shift,want_error,last_fault;
    integer ai=0,ri[4],cycles=0;
    logic active=0,source_fire=0,block_output=0;
    logic [3:0] stalled=0;
    logic [137:0] held;
    logic [31:0] rng=32'h02606912;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=block_output ? 4'd0 : rng[3:0];
            if(ai>=2) cancel_mask=cancel_test;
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
        if (cycles>1000000) $fatal(1,"Shared quantizer timeout: cols=%0d input=%0d qdone=%0b fdone=%0b",cols,ai,dut.quant_finished,dut.fdone);
        if (!resetn) begin source_fire=0; stalled=0; end
        else begin
            for(integer p=0;p<4;p++)
                if (stalled[p] && !cancel_mask[p] && (!out_valid[p] || {out_shift,out_last,out_data}!==held)) $fatal(1,"Vector output changed under stall");
            stalled=out_valid & ~out_ready; held={out_shift,out_last,out_data};
            source_fire=in_valid&&in_ready;
            if (source_fire) ai++;
            for(integer p=0;p<4;p++) if (out_valid[p] && out_ready[p]) begin
                if (!active || ri[p]>=cols/8 || out_data!==expected[ri[p]] || out_last!==(ri[p]==cols/8-1) || $signed(out_shift)!=shift)
                    $fatal(1,"Vector output mismatch beat %0d shift=%0d expected=%0d",ri[p],out_shift,shift);
                ri[p]++;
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
        for(integer p=0;p<4;p++)
            if((!cmd_enable[p] && ri[p]!=0) || (cmd_enable[p] && !cancel_mask[p] && ri[p]!=cols/8)) $fatal(1,"Healthy shared lane incomplete");
        if (busy || errors!==3'(want_error) || ai!=cols/8) $fatal(1,"Vector completion mismatch");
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
            ai=0; for(integer p=0;p<4;p++) ri[p]=0; start(cols); active=1; finish();
        end
        cols=64; shift=-14; want_error=0; last_fault=0;
        for (int i=0;i<8;i++) begin inputs[i]={8{16'h3f80}}; expected[i]={8{16'h4000}}; end
        for(integer c=0;c<16;c++) begin
            cancel_test=c;cancel_mask=0;ai=0;
            for(integer p=0;p<4;p++) ri[p]=0;
            start(cols);active=1;finish();
        end
        cancel_test=0;cancel_mask=0;
        for (int phase=0;phase<2;phase++) begin
            ai=0; for(integer p=0;p<4;p++) ri[p]=0; block_output=1; start(cols); active=1;
            if (phase==0) wait(ai==2); else wait(|out_valid);
            @(negedge clk); #1; resetn=0; active=0;
            repeat(3) @(negedge clk); #1;
            if (busy || done || out_valid || errors) $fatal(1,"Vector reset failed");
            resetn=1; block_output=0; ai=0; for(integer p=0;p<4;p++) ri[p]=0; start(cols); active=1; finish();
        end
        $display("PASS: %0d shared BF16 vectors, 16 cancellation masks, invalid dimensions, independent stalls and reset",count);
        $finish;
    end
endmodule
