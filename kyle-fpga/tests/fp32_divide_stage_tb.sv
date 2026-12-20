`timescale 1ns / 1ps
// Check exact outputs, handshake capture and latency against the pre-cut RTL.
module fp32_divide_stage_tb;
    import bitnet_fp32_pkg::*;
    logic clk=0, resetn=0, in_valid=0;
    always #5 clk=~clk;
    logic [31:0] in_a=0, in_b=0, candidate_value, baseline_value;
    logic candidate_ready, baseline_ready, candidate_valid, baseline_valid;
    fp32_divide candidate(clk,resetn,in_valid,candidate_ready,in_a,in_b,
                          candidate_valid,candidate_value);
    fp32_divide_baseline baseline(clk,resetn,in_valid,baseline_ready,in_a,in_b,
                                  baseline_valid,baseline_value);
    logic [95:0] vectors[0:4095];
    logic [31:0] expected, a, b;
    integer cases, finite_cases=0, special_cases=0;
    integer baseline_latency, candidate_latency, elapsed;
    logic special;

    task automatic reset_core;
        @(negedge clk); resetn=0; in_valid=0;
        repeat(2) @(negedge clk);
        if (candidate_ready || baseline_ready || candidate_valid || baseline_valid)
            $fatal(1,"Divider reset interface invalid");
        resetn=1;
        @(negedge clk);
    endtask

    task automatic check_case(input integer index);
        a=vectors[index][31:0]; b=vectors[index][63:32];
        expected=vectors[index][95:64];
        special=fp32_is_nan(a) || fp32_is_nan(b) || fp32_is_inf(a) ||
                fp32_is_inf(b) || a[30:0]==0 || b[30:0]==0;
        if (!candidate_ready || !baseline_ready) $fatal(1,"Not ready before request");
        in_a=a; in_b=b; in_valid=1;
        baseline_latency=-1; candidate_latency=-1;
        for (elapsed=0;elapsed<=32;elapsed++) begin
            @(negedge clk);
            if (baseline_valid) begin
                if (baseline_latency>=0 || baseline_value!==expected)
                    $fatal(1,"Baseline result case %0d a=%h b=%h got=%h expected=%h",index,a,b,baseline_value,expected);
                baseline_latency=elapsed;
            end
            if (candidate_valid) begin
                if (candidate_latency>=0 || candidate_value!==expected)
                    $fatal(1,"Candidate result case %0d a=%h b=%h got=%h expected=%h",index,a,b,candidate_value,expected);
                candidate_latency=elapsed;
            end
            if (elapsed==0) begin
                // The next request's operands may change immediately after acceptance.
                in_valid=0; in_a=32'h7fc00000; in_b=0;
            end
            if (special || elapsed==32) break;
            if (!special && elapsed<30 && baseline_ready)
                $fatal(1,"Baseline ready while active");
            if (!special && elapsed<32 && candidate_ready)
                $fatal(1,"Candidate ready while active");
        end
        if (baseline_latency!=(special ? 0 : 30) || candidate_latency!=(special ? 0 : 32))
            $fatal(1,"Latency case %0d baseline=%0d candidate=%0d special=%b",index,baseline_latency,candidate_latency,special);
        if (!candidate_ready || !baseline_ready) $fatal(1,"Not ready at completion");
        if (special) special_cases++; else finite_cases++;
    endtask

    initial begin
        if (!$value$plusargs("CASES=%d",cases) || cases>4096) $fatal(1,"Missing/oversized cases");
        $readmemh("divide_vectors.hex",vectors,0,cases-1);
        reset_core();
        for (integer index=0;index<cases;index++) check_case(index);
        // Abort an active recurrence and prove recovery with an exact quotient.
        in_a=32'h40000000; in_b=32'h40400000; in_valid=1;
        @(negedge clk); in_valid=0;
        repeat(5) @(negedge clk);
        reset_core();
        vectors[0]={32'h3f800000,32'h40800000,32'h40800000};
        check_case(0);
        @(negedge clk);
        if (candidate_valid || baseline_valid) $fatal(1,"Output valid did not clear");
        $display("PASS: %0d divider cases; %0d finite latency 30 -> 32; %0d special latency 0; changing inputs, reset, output pulse",cases+1,finite_cases,special_cases);
        $finish;
    end
endmodule
