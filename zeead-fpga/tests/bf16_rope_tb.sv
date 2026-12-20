`timescale 1ns / 1ps
module bf16_rope_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0;
    logic [15:0] in_low=0,in_high=0,in_cos=0,in_sin=0,out_low,out_high;
    logic in_last=0,out_last,out_error;
    bf16_rope_pair dut(.*);
    logic [98:0] vectors[0:199999];
    integer count,source_index=0,result_index=0,cycles=0;
    logic source_fire=0,stalled=0,active=1;
    logic [33:0] held_result;
    logic [31:0] rng=32'h123abc;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<11;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count && rng[7:4]<12;
                if (source_index<count)
                    {in_last,in_sin,in_cos,in_high,in_low}=vectors[source_index][64:0];
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>1000000) $fatal(1,"RoPE timeout");
        if (!resetn) begin source_fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || {out_error,out_last,out_high,out_low}!==held_result))
                $fatal(1,"RoPE output changed under backpressure");
            stalled=out_valid&&!out_ready; held_result={out_error,out_last,out_high,out_low};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (result_index>=source_index || {out_error,out_last,out_high,out_low}!==vectors[result_index][98:65])
                    $fatal(1,"RoPE mismatch case %0d: got=%h expected=%h input=%h",result_index,
                        {out_error,out_last,out_high,out_low},vectors[result_index][98:65],vectors[result_index][64:0]);
                result_index++;
            end
        end
    end
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count>200000) $fatal(1,"Missing/oversized vectors");
        $readmemh("rope_vectors.hex",vectors,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1;
        if (source_index!=count || out_valid) $fatal(1,"Undrained pipeline");
        active=0; out_ready=0; in_valid=1;
        in_low=16'h3f80; in_high=16'h4000; in_cos=16'h3f80; in_sin=0; in_last=1;
        wait(out_valid); @(negedge clk); #1; in_valid=0;
        if (!out_valid || in_ready || out_low!=16'h3f80 || out_high!=16'h4000 || !out_last || out_error)
            $fatal(1,"RoPE reset setup failed");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid || in_ready) $fatal(1,"RoPE reset failed");
        resetn=1; in_valid=1;
        @(negedge clk); #1; in_valid=0;
        wait(out_valid); @(negedge clk); #1;
        if (!out_valid || out_low!=16'h3f80 || out_high!=16'h4000 || !out_last || out_error)
            $fatal(1,"RoPE reset recovery failed");
        $display("PASS: %0d RoPE pairs, stalls, last markers and reset",count);
        $finish;
    end
endmodule
