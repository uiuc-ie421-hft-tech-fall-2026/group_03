`timescale 1ns / 1ps
// Integer dot-product primitive. One beat contains LANES signed activations and
// LANES two-bit ternary codes (-1=0, 0=1, +1=2; 3 is an error).
// Lane zero is in the least significant bits, matching the packed DDR image.
// Packets end with in_last. The producer must keep data stable until accepted.
// An invalid code poisons the packet but is evaluated as zero; consumers must
// reject results with out_error. Reset discards any partial packet/result.
// Packet sums must fit ACC_W. The default safely covers the target's maximum
// 6912-term dot product for both int8 and int16 activation coefficients.
module ternary_dot #(
    parameter integer LANES = 16,
    parameter integer ACT_W = 8,
    parameter integer ACC_W = 32
) (
    input  logic clk,
    input  logic resetn,
    input  logic in_valid,
    output logic in_ready,
    input  logic [LANES*ACT_W-1:0] in_activations,
    input  logic [LANES*2-1:0] in_weights,
    input  logic in_last,
    output logic out_valid,
    input  logic out_ready,
    output logic signed [ACC_W-1:0] out_sum,
    output logic out_error
);
    // Every binary reduction level is registered. This prevents synthesis from
    // reassociating a wide DSP sum into a long combinational cascade.
    localparam integer SUM_W = ACT_W + 1 + $clog2(LANES);
    localparam integer LEVELS = $clog2(LANES);
    logic [LEVELS:0] valid_pipe, last_pipe, error_pipe, ready_pipe;
    logic signed [SUM_W-1:0] products [0:LANES-1];
    logic [LANES-1:0] bad_code;
    logic signed [SUM_W-1:0] final_sum;
    logic signed [ACC_W-1:0] accumulator;
    logic packet_error;
    wire accumulate_ready = !out_valid || out_ready;

    initial begin
        if (LANES < 1 || (LANES & (LANES-1)) != 0)
            $fatal(1, "LANES must be a power of two");
        if (ACT_W != 8 && ACT_W != 16)
            $fatal(1, "ACT_W must be 8 or 16");
        if (ACC_W < SUM_W) $fatal(1, "ACC_W too small for one beat");
    end
    for (genvar lane=0; lane<LANES; lane++) begin : terms
        wire signed [ACT_W-1:0] activation = in_activations[lane*ACT_W +: ACT_W];
        logic signed [1:0] factor;
        always_comb begin
            bad_code[lane] = 0;
            case (in_weights[lane*2 +: 2])
                0: factor = -2'sd1;
                1: factor = 2'sd0;
                2: factor = 2'sd1;
                default: begin factor=0; bad_code[lane]=1; end
            endcase
        end
        // The signed product includes the extra bit needed for -MIN_INT.
        // Map this registered product to a DSP multiplier instead of a wide
        // LUT negation/zero-selection network.
        (* use_dsp="yes" *) wire signed [ACT_W+1:0] product = activation * factor;
        assign products[lane] = product;
    end
    assign ready_pipe[LEVELS] = !valid_pipe[LEVELS] || accumulate_ready;
    assign in_ready = resetn && ready_pipe[0];
    for (genvar level=0; level<=LEVELS; level++) begin : reduction
        localparam integer COUNT = LANES >> level;
        // Reserve DSPs for products and the first adder level. The next
        // registered level remains exact in LUTs, freeing DSPs for HP3.
        localparam DSP_STYLE = level<2 ? "yes" : "no";
        (* use_dsp=DSP_STYLE *) logic signed [SUM_W-1:0] sums [0:COUNT-1];
        if (level<LEVELS) assign ready_pipe[level] = !valid_pipe[level] || ready_pipe[level+1];
        for (genvar node=0; node<COUNT; node++) begin : nodes
            if (level==0) begin
                always_ff @(posedge clk) begin
                    if (ready_pipe[level] && resetn && in_valid)
                        sums[node] <= products[node];
                end
            end else begin
                always_ff @(posedge clk) begin
                    if (ready_pipe[level] && resetn && valid_pipe[level-1])
                        sums[node] <= reduction[level-1].sums[2*node] +
                                      reduction[level-1].sums[2*node+1];
                end
            end
        end
        if (level==LEVELS) assign final_sum = sums[0];
        always_ff @(posedge clk) begin
            if (!resetn) begin
                valid_pipe[level]<=0; last_pipe[level]<=0; error_pipe[level]<=0;
            end else if (ready_pipe[level]) begin
                if (level==0) begin
                    valid_pipe[level]<=in_valid;
                    last_pipe[level]<=in_last;
                    error_pipe[level]<=|bad_code;
                end else begin
                    valid_pipe[level]<=valid_pipe[level-1];
                    last_pipe[level]<=last_pipe[level-1];
                    error_pipe[level]<=error_pipe[level-1];
                end
            end
        end
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            accumulator<='0; packet_error<=0;
            out_valid<=0; out_sum<='0; out_error<=0;
        end else begin
            if (out_valid && out_ready) out_valid<=0;
            if (valid_pipe[LEVELS] && accumulate_ready) begin
                if (last_pipe[LEVELS]) begin
                    out_sum<=accumulator+final_sum;
                    out_error<=packet_error || error_pipe[LEVELS];
                    out_valid<=1; accumulator<='0; packet_error<=0;
                end else begin
                    accumulator<=accumulator+final_sum;
                    packet_error<=packet_error || error_pipe[LEVELS];
                end
            end
        end
    end
endmodule
