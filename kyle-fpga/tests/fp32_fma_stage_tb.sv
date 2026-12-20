`timescale 1ns / 1ps
module fp32_fma_stage_tb;
    logic clk=0,resetn=0,in_valid=0,out_ready=0;
    always #5 clk=~clk;
    logic [31:0] a=0,b=0,c=0,b_value,c_value;
    logic b_ready,c_ready,b_valid,c_valid;
    fp32_fma_baseline baseline(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_ready(b_ready),
        .in_a(a),.in_b(b),.in_c(c),.out_valid(b_valid),.out_ready(out_ready),.out_value(b_value));
    fp32_fma candidate(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_ready(c_ready),
        .in_a(a),.in_b(b),.in_c(c),.out_valid(c_valid),.out_ready(out_ready),.out_value(c_value));
    logic exp_in_valid=0,exp_out_ready=0,eb_ready,ec_ready,eb_valid,ec_valid,eb_error,ec_error;
    logic [31:0] exp_input=0,eb_value,ec_value;
    fp32_exp_negative_baseline exp_baseline(.clk(clk),.resetn(resetn),.in_valid(exp_in_valid),
        .in_ready(eb_ready),.in_value(exp_input),.out_valid(eb_valid),.out_ready(exp_out_ready),
        .out_value(eb_value),.out_error(eb_error));
    fp32_exp_negative exp_candidate(.clk(clk),.resetn(resetn),.in_valid(exp_in_valid),
        .in_ready(ec_ready),.in_value(exp_input),.out_valid(ec_valid),.out_ready(exp_out_ready),
        .out_value(ec_value),.out_error(ec_error));
    logic [127:0] fma_vectors[0:4095];
    logic [64:0] exp_vectors[0:511];
    integer fma_count,exp_count,elapsed,b_cycle,c_cycle,file;
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; in_valid=0; out_ready=0; exp_in_valid=0; exp_out_ready=0;
        repeat(3) @(negedge clk); #1;
        if(b_ready || c_ready || b_valid || c_valid || eb_ready || ec_ready || eb_valid || ec_valid)
            $fatal(1,"Reset interfaces active");
        resetn=1;
    endtask
    task automatic issue(input logic [95:0] operands);
        @(negedge clk); #1;
        if(!b_ready || !c_ready) $fatal(1,"FMA not ready");
        {a,b,c}=operands; in_valid=1;
        @(negedge clk); #1; in_valid=0;
        a=32'h7fc00000; b=32'h7fc00000; c=32'h7fc00000;
    endtask
    initial begin
        if(!$value$plusargs("FMAS=%d",fma_count) || !$value$plusargs("EXPS=%d",exp_count) ||
           fma_count>4096 || exp_count>512) $fatal(1,"Missing/oversized bounded cases");
        $readmemh("fma-vectors.hex",fma_vectors,0,fma_count-1);
        $readmemh("exp-vectors.hex",exp_vectors,0,exp_count-1);
        file=$fopen("latency.jsonl","w"); if(!file) $fatal(1,"Latency output unavailable");
        reset_core();
        // Includes each multiply/normalize/align/round state and held output.
        for(integer stage=0;stage<13;stage++) begin
            issue({32'h3f800000,32'h3f800000,32'h3f800000});
            repeat(stage) @(negedge clk);
            reset_core(); repeat(3) @(negedge clk); #1;
            if(b_valid || c_valid || !b_ready || !c_ready) $fatal(1,"Stale FMA after reset");
        end
        for(integer index=0;index<fma_count;index++) begin
            issue(fma_vectors[index][127:32]); b_cycle=-1; c_cycle=-1;
            for(elapsed=0;elapsed<32;elapsed++) begin
                if(b_valid && b_cycle<0) b_cycle=elapsed;
                if(c_valid && c_cycle<0) c_cycle=elapsed;
                if(b_cycle>=0 && c_cycle>=0) break;
                @(negedge clk); #1;
            end
            if(b_cycle<0 || c_cycle-b_cycle!=1 || b_value!==fma_vectors[index][31:0] || c_value!==b_value)
                $fatal(1,"FMA case%0d mismatch baseline%h candidate%h expected%h latency%0d/%0d",index,b_value,c_value,fma_vectors[index][31:0],b_cycle,c_cycle);
            if(candidate.product!==baseline.product)
                $fatal(1,"FMA full packed product mismatch case%0d",index);
            repeat(index%4) begin
                @(negedge clk); #1;
                if(!b_valid || !c_valid || b_ready || c_ready || b_value!==c_value || c_value!==fma_vectors[index][31:0])
                    $fatal(1,"FMA stalled output changed");
            end
            if(index==0) $fdisplay(file,"{\"kind\":\"fma\",\"baseline_cycles\":%0d,\"candidate_cycles\":%0d,\"added_cycles\":1}",b_cycle,c_cycle);
            out_ready=1; @(negedge clk); #1; out_ready=0;
        end
        // Abort nested FMA work and recover before exact exponential cases.
        for(integer stage=0;stage<15;stage++) begin
            @(negedge clk); #1; exp_input=32'hbf800000; exp_in_valid=1;
            @(negedge clk); #1; exp_in_valid=0;
            repeat(stage) @(negedge clk);
            reset_core(); repeat(3) @(negedge clk); #1;
            if(eb_valid || ec_valid || !eb_ready || !ec_ready) $fatal(1,"Stale exponential after reset");
        end
        for(integer index=0;index<exp_count;index++) begin
            @(negedge clk); #1;
            if(!eb_ready || !ec_ready) $fatal(1,"Exponential not ready");
            exp_input=exp_vectors[index][31:0]; exp_in_valid=1;
            @(negedge clk); #1; exp_in_valid=0; exp_input=32'h7fc00000;
            b_cycle=-1; c_cycle=-1;
            for(elapsed=0;elapsed<256;elapsed++) begin
                if(eb_valid && b_cycle<0) b_cycle=elapsed;
                if(ec_valid && c_cycle<0) c_cycle=elapsed;
                if(b_cycle>=0 && c_cycle>=0) break;
                @(negedge clk); #1;
            end
            if(b_cycle<0 || {eb_error,eb_value}!==exp_vectors[index][64:32] || {ec_error,ec_value}!=={eb_error,eb_value})
                $fatal(1,"Exponential case%0d mismatch",index);
            if(c_cycle-b_cycle!=((b_cycle==0) ? 0 : 13)) $fatal(1,"Exponential latency mismatch");
            repeat(index%4) begin
                @(negedge clk); #1;
                if(!eb_valid || !ec_valid || eb_ready || ec_ready || {eb_error,eb_value}!=={ec_error,ec_value} || {ec_error,ec_value}!==exp_vectors[index][64:32])
                    $fatal(1,"Exponential stalled output changed");
            end
            $fdisplay(file,"{\"kind\":\"exp\",\"case\":%0d,\"baseline_cycles\":%0d,\"candidate_cycles\":%0d,\"added_cycles\":%0d}",index,b_cycle,c_cycle,c_cycle-b_cycle);
            exp_out_ready=1; @(negedge clk); #1; exp_out_ready=0;
        end
        $fclose(file);
        $display("PASS: %0d bounded FMA cases vs actual baseline/native fmaf, %0d exponential cases vs actual baseline/SLEEF, exact latency and stalls/reset",fma_count,exp_count);
        $finish;
    end
endmodule
