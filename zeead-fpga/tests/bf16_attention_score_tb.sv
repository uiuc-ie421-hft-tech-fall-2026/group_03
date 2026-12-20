`timescale 1ns / 1ps
module bf16_attention_score_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,in_last=0,out_valid,out_ready=0;
    logic [15:0] in_q=0,in_k=0,out_dot,out_score;
    logic [1:0] out_errors;
    bf16_attention_score dut(.*);
    logic [32:0] pairs[0:262143];
    logic [33:0] scores[0:2047];
    integer count,source_index=0,result_index=0,cycles=0;
    logic source_fire=0,stalled=0,active=1;
    logic [33:0] held;
    logic [31:0] rng=32'h128abc;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<8;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count*128 && rng[7:4]<12;
                if (source_index<count*128) {in_last,in_k,in_q}=pairs[source_index];
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>2000000) $fatal(1,"Attention score timeout");
        if (!resetn) begin source_fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || {out_errors,out_score,out_dot}!==held))
                $fatal(1,"Score changed under backpressure");
            stalled=out_valid&&!out_ready; held={out_errors,out_score,out_dot};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (source_index<(result_index+1)*128 ||
                    {out_errors,out_score,out_dot}!==scores[result_index])
                    $fatal(1,"Score mismatch head %0d got=%h expected=%h",result_index,
                        {out_errors,out_score,out_dot},scores[result_index]);
                result_index++;
            end
        end
    end
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; in_valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (in_ready || out_valid) $fatal(1,"Reset interface active");
        resetn=1;
    endtask
    task automatic ones(input integer elements);
        time first_time;
        for (integer i=0;i<elements;i++) begin
            @(negedge clk); #1; in_valid=1; in_q=16'h3f80; in_k=16'h3f80; in_last=i==127;
            do @(posedge clk); while (!in_ready);
            if (i==0) first_time=$time;
            else if ($time-first_time!=20*i) $fatal(1,"Score input throughput below one pair per two cycles");
        end
        @(negedge clk); #1; in_valid=0;
    endtask
    task automatic check_one;
        wait(out_valid); @(negedge clk); #1;
        if (out_dot!=16'h4300 || out_score!=16'h4135 || out_errors || in_ready)
            $fatal(1,"Reset recovery score incorrect: %h %h %h",out_dot,out_score,out_errors);
        repeat(12) @(negedge clk); #1;
        if (!out_valid || out_dot!=16'h4300 || out_score!=16'h4135 || out_errors)
            $fatal(1,"Held recovery score changed");
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count>2048) $fatal(1,"Missing/oversized vectors");
        $readmemh("pairs.hex",pairs,0,count*128-1);
        $readmemh("scores.hex",scores,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1;
        active=0; out_ready=0; in_valid=0;
        // Abandon a partial dot, then abandon a blocked completed score.
        ones(19); reset_core(); ones(128); check_one();
        reset_core(); ones(128); check_one();
        out_ready=1; @(negedge clk); #1;
        if (out_valid) $fatal(1,"Score did not drain");
        $display("PASS: %0d heads, %0d pairs, input/output stalls, marker errors and reset",count,count*128);
        $finish;
    end
endmodule
