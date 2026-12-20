`timescale 1ns / 1ps
// White-box check of the registered scale product and unchanged FP32 round
// chain for every possible BF16 dot value, including zeros, subnormals,
// infinities, and NaNs.
module qk_scale_exhaustive_tb;
    import bitnet_fp32_pkg::*;
    logic clk=0,resetn=0;
    always #5 clk=~clk;
    logic cmd_ready,busy,done,q_ready,k_ready,out_valid,out_last;
    logic [2:0] errors;
    logic [15:0] out_score;
    attention_qk_engine dut(
        .clk(clk),.resetn(resetn),.cmd_valid(1'b0),.cmd_ready(cmd_ready),
        .cmd_tokens(13'd0),.cmd_position(13'd0),.ack(1'b0),
        .busy(busy),.done(done),.errors(errors),
        .q_data(128'd0),.k_data(128'd0),.q_valid(1'b0),.q_last(1'b0),
        .k_valid(1'b0),.k_last(1'b0),.q_ready(q_ready),.k_ready(k_ready),
        .out_score(out_score),.out_valid(out_valid),.out_last(out_last),.out_ready(1'b0)
    );
    fp32_partial_t expected_partial;
    logic [31:0] expected_round;
    initial begin
        repeat(3) @(negedge clk);
        resetn=1;
        for(integer value=0;value<65536;value++) begin
            @(negedge clk);
            dut.dot_bf16=16'(value);
            dut.state=dut.SCALE; // Inject only this post-dot pipeline.
            expected_partial=fp32_mul_partial({16'(value),16'd0},32'h3db504f3);
            expected_round=fp32_round(expected_partial);
            @(posedge clk); #1; // registered 8x24 product
            @(posedge clk); #1; // exact fp32_partial_t assembly
            if(dut.scale_partial !== expected_partial)
                $fatal(1,"partial mismatch BF16=%h got=%h expected=%h",
                       16'(value),dut.scale_partial,expected_partial);
            repeat(4) begin @(posedge clk); #1; end
            if(dut.score_fp32 !== expected_round)
                $fatal(1,"rounded mismatch BF16=%h got=%h expected=%h",
                       16'(value),dut.score_fp32,expected_round);
        end
        $display("PASS: all 65536 BF16 scale partials and FP32 rounded scores exact");
        $finish;
    end
    initial begin #10000000; $fatal(1,"scale exhaustive watchdog"); end
endmodule
