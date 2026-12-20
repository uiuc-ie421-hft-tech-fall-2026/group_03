`timescale 1ns / 1ps
module bf16_to_shared_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0,out_error;
    logic [15:0] in_value=0;
    logic [7:0] in_maximum_exponent=0;
    logic signed [15:0] out_coefficient;
    bf16_to_shared dut(.*);
    logic [40:0] vectors[0:655359];
    integer count,source_index=0,result_index=0,cycles=0;
    logic source_fire=0,stalled=0,active=1;
    logic [16:0] held_result;
    logic [31:0] rng=32'hbf162600;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<11;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count && rng[7:4]<12;
                if (source_index<count) begin
                    in_value=vectors[source_index][15:0];
                    in_maximum_exponent=vectors[source_index][23:16];
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>2000000) $fatal(1,"Shared conversion timed out");
        if (!resetn) begin source_fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || {out_error,out_coefficient}!==held_result))
                $fatal(1,"Conversion changed under backpressure");
            stalled=out_valid&&!out_ready; held_result={out_error,out_coefficient};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (result_index>=source_index || {out_error,out_coefficient}!==vectors[result_index][40:24])
                    $fatal(1,"BF16 converter mismatch at case %0d",result_index);
                result_index++;
            end
        end
    end
    initial begin
        if (!$value$plusargs("VECTORS=%d",count)) $fatal(1,"Missing vector count");
        $readmemh("shared_vectors.hex",vectors,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1;
        if (source_index!=count || out_valid) $fatal(1,"Undrained converter");
        active=0; out_ready=0; in_valid=1; in_value=16'h3f80; in_maximum_exponent=127;
        @(negedge clk); #1; in_valid=0;
        if (!out_valid || out_coefficient!=16384 || out_error) $fatal(1,"Pending-reset setup failed");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid || in_ready) $fatal(1,"Converter reset failed");
        resetn=1; in_valid=1; in_value=16'hbf80;
        @(negedge clk); #1; in_valid=0;
        if (!out_valid || out_coefficient!=-16384 || out_error) $fatal(1,"Converter reset recovery failed");
        $display("PASS: %0d BF16/shared-exponent conversions with backpressure and reset",count);
        $finish;
    end
endmodule
