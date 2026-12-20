`timescale 1ns / 1ps
module bf16_scale_tb #(parameter integer MULTIPLY=0);
    localparam integer RESET_SETTLE_CYCLES=MULTIPLY ? 8 : 16;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0;
    logic signed [31:0] in_sum=0;
    logic signed [8:0] in_shift=0;
    logic [15:0] in_weight_scale=0,out_value;
    logic in_last=0,in_error=0,out_last,out_error;
    if (MULTIPLY) begin : mul
        bf16_mul dut(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_ready(in_ready),
            .in_a(in_sum[15:0]),.in_b(in_weight_scale),.in_last(in_last),.in_error(in_error),
            .out_valid(out_valid),.out_ready(out_ready),.out_value(out_value),.out_last(out_last),.out_error(out_error));
    end else begin : scale
        bf16_projection_scale dut(.*);
    end
    logic [76:0] vectors[0:1999999];
    integer count,source_index=0,result_index=0,cycles=0;
    logic source_fire=0,stalled=0,active=1;
    logic [17:0] held_result;
    logic [31:0] rng=32'hbf16abcd;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<11;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count && rng[7:4]<12;
                if (source_index<count) begin
                    in_sum=vectors[source_index][31:0]; in_shift=vectors[source_index][40:32];
                    in_weight_scale=vectors[source_index][56:41];
                    in_last=vectors[source_index][57]; in_error=vectors[source_index][58];
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>4000000) $fatal(1,"Scale simulation timeout");
        if (!resetn) begin source_fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || {out_error,out_last,out_value}!==held_result))
                $fatal(1,"Output changed under backpressure");
            stalled=out_valid&&!out_ready; held_result={out_error,out_last,out_value};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (result_index>=source_index || {out_error,out_last,out_value}!==vectors[result_index][76:59])
                    $fatal(1,"Scale mismatch case %0d: input=%h got=%h expected=%h",result_index,
                        vectors[result_index][58:0],{out_error,out_last,out_value},vectors[result_index][76:59]);
                result_index++;
            end
        end
    end
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count>2000000) $fatal(1,"Missing/oversized vectors");
        $readmemh("scale_vectors.hex",vectors,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1;
        if (source_index!=count || out_valid) $fatal(1,"Undrained pipeline");
        active=0; out_ready=0; in_valid=1;
        in_sum=MULTIPLY ? 32'h3f80 : 1; in_shift=0; in_weight_scale=16'h3f80; in_last=1; in_error=0;
        // Fill every stage while the output is blocked, then discard all work.
        repeat(RESET_SETTLE_CYCLES) @(negedge clk); #1; in_valid=0;
        if (!out_valid || in_ready || out_value!=16'h3f80 || !out_last || out_error) $fatal(1,"Reset setup failed");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid || in_ready) $fatal(1,"Pipeline reset failed");
        resetn=1; in_valid=1; in_error=1;
        @(negedge clk); #1; in_valid=0;
        repeat(RESET_SETTLE_CYCLES) @(negedge clk); #1;
        if (!out_valid || out_value!=16'h3f80 || !out_last || !out_error) $fatal(1,"Reset recovery failed");
        $display("PASS: %0d BF16 arithmetic cases, multiply=%0d, backpressure and reset",count,MULTIPLY);
        $finish;
    end
endmodule
