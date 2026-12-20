`timescale 1ns / 1ps
module fp32_fma_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0;
    logic [31:0] in_a=0,in_b=0,in_c=0,out_value;
    logic [127:0] vectors[0:99999];
    integer count,cycle=0;
    fp32_fma dut(.*);
    always @(posedge clk) begin
        cycle++;
        if (cycle>2000000) $fatal(1,"FMA timeout");
    end
    task automatic reset_core;
        @(negedge clk); resetn=0; in_valid=0; out_ready=0;
        repeat(3) @(negedge clk);
        if (in_ready || out_valid) $fatal(1,"FMA reset handshake");
        resetn=1;
    endtask
    task automatic issue(input logic [95:0] operands);
        @(negedge clk);
        if (!in_ready) $fatal(1,"FMA not ready");
        {in_a,in_b,in_c}=operands; in_valid=1;
        @(negedge clk); in_valid=0;
        in_a=32'h7fc00000; in_b=32'h7fc00000; in_c=32'h7fc00000;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count<=0 || count>100000)
            $fatal(1,"FMA case count");
        $readmemh("vectors.hex",vectors,0,count-1);
        reset_core();
        // Reset during each arithmetic stage and while holding an output.
        for (integer stage=0;stage<5;stage++) begin
            issue({32'h3f800000,32'h3f800000,32'h3f800000});
            repeat(stage) @(negedge clk);
            reset_core();
            repeat(5) @(negedge clk);
            if (out_valid || !in_ready) $fatal(1,"FMA stale result after reset");
        end
        for (integer i=0;i<count;i++) begin
            issue(vectors[i][127:32]);
            while (!out_valid) @(negedge clk);
            if (out_value!==vectors[i][31:0])
                $fatal(1,"FMA mismatch %0d operands=%h got=%h expected=%h",
                       i,vectors[i][127:32],out_value,vectors[i][31:0]);
            repeat(i%4) begin
                @(negedge clk);
                if (!out_valid || in_ready || out_value!==vectors[i][31:0])
                    $fatal(1,"FMA unstable stalled output");
            end
            out_ready=1;
            @(negedge clk); out_ready=0;
        end
        $display("PASS: %0d fused operations, output stalls and reset in all stages",count);
        $finish;
    end
endmodule
