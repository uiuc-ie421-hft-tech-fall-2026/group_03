`timescale 1ns / 1ps
module rope_round_stage_tb;
    logic clk=0, resetn=0, in_valid=0, out_ready=0;
    always #5 clk=~clk;
    logic [11:0] in_position=0;
    logic [5:0] in_dimension=0;
    logic candidate_ready, baseline_ready, candidate_valid, baseline_valid;
    logic [15:0] candidate_cos,candidate_sin,baseline_cos,baseline_sin;
    rope_coefficients candidate(clk,resetn,in_valid,candidate_ready,in_position,in_dimension,
                                candidate_valid,out_ready,candidate_cos,candidate_sin);
    rope_coefficients_baseline baseline(clk,resetn,in_valid,baseline_ready,in_position,in_dimension,
                                        baseline_valid,out_ready,baseline_cos,baseline_sin);
    logic [63:0] vectors[0:2047];
    logic [31:0] expected;
    logic [11:0] position;
    integer baseline_latency,candidate_latency,elapsed,cases;
    integer zero_cases=0,nonzero_cases=0;

    task automatic reset_core;
        resetn=0; in_valid=0; out_ready=0;
        repeat(3) @(negedge clk);
        if(candidate_valid || baseline_valid || candidate_ready || baseline_ready)
            $fatal(1,"Coefficient reset interface invalid");
        resetn=1;
        @(negedge clk);
    endtask

    task automatic check_case(input integer index);
        expected=vectors[index][31:0]; position=vectors[index][49:38];
        if(!candidate_ready || !baseline_ready) $fatal(1,"Coefficient request not ready");
        in_position=position; in_dimension=vectors[index][37:32]; in_valid=1;
        baseline_latency=-1; candidate_latency=-1;
        for(elapsed=0;elapsed<=106;elapsed++) begin
            @(negedge clk);
            if(baseline_valid) begin
                if({baseline_sin,baseline_cos}!==expected)
                    $fatal(1,"Baseline mismatch case%0d position%0d dimension%0d got%h expected%h",index,position,vectors[index][37:32],{baseline_sin,baseline_cos},expected);
                if(baseline_latency<0) baseline_latency=elapsed;
            end
            if(candidate_valid) begin
                if({candidate_sin,candidate_cos}!==expected)
                    $fatal(1,"Candidate mismatch case%0d position%0d dimension%0d got%h expected%h",index,position,vectors[index][37:32],{candidate_sin,candidate_cos},expected);
                candidate_latency=elapsed;
                break;
            end
            if(elapsed==0) begin
                in_valid=0; in_position=4095; in_dimension=63;
            end
            if(candidate_ready || baseline_ready) $fatal(1,"Ready during active coefficient request");
        end
        if(baseline_latency!=(position==0 ? 6 : 103) || candidate_latency!=(position==0 ? 8 : 106))
            $fatal(1,"Coefficient latency baseline%0d candidate%0d position%0d",baseline_latency,candidate_latency,position);
        repeat(3) begin
            @(negedge clk);
            if(!candidate_valid || !baseline_valid || candidate_ready || baseline_ready ||
               {candidate_sin,candidate_cos}!==expected || {baseline_sin,baseline_cos}!==expected)
                $fatal(1,"Coefficient output changed under backpressure");
        end
        out_ready=1; @(negedge clk); out_ready=0;
        if(candidate_valid || baseline_valid || !candidate_ready || !baseline_ready)
            $fatal(1,"Coefficient output did not drain");
        if(position==0) zero_cases++; else nonzero_cases++;
    endtask

    initial begin
        if(!$value$plusargs("CASES=%d",cases) || cases>2048) $fatal(1,"Missing/oversized coefficient cases");
        $readmemh("vectors.hex",vectors,0,cases-1);
        reset_core();
        for(integer index=0;index<cases;index++) check_case(index);
        in_position=4095; in_dimension=0; in_valid=1;
        @(negedge clk); in_valid=0; repeat(20) @(negedge clk);
        reset_core(); check_case(63);
        $display("PASS: %0d exact coefficient cases; %0d zero latency6->8; %0d nonzero latency103->106; input capture, stalls and reset",cases+1,zero_cases,nonzero_cases);
        $finish;
    end
endmodule
