`timescale 1ns / 1ps
// Timing fixture only, never a deployment wrapper. Boundary registers model
// neighboring synchronous logic and ensure that every arithmetic/handshake path
// has real launch/capture registers on the same clock tree. Independently
// registering ready/valid changes stream semantics, so this fixture is not used
// for functional simulation or as an AXI/stream adapter.
module ternary_dot_timing (
    input logic clk, resetn,
    input logic in_valid, in_last,
    input logic [127:0] in_activations,
    input logic [31:0] in_weights,
    input logic out_ready,
    output logic in_ready, out_valid, out_error,
    output logic signed [31:0] out_sum
);
    logic resetn_q, in_valid_q, in_last_q, out_ready_q;
    logic [127:0] activations_q;
    logic [31:0] weights_q;
    logic in_ready_d, out_valid_d, out_error_d;
    logic signed [31:0] sum_d;
    always_ff @(posedge clk) begin
        resetn_q <= resetn;
        in_valid_q <= in_valid;
        in_last_q <= in_last;
        out_ready_q <= out_ready;
        activations_q <= in_activations;
        weights_q <= in_weights;
        in_ready <= in_ready_d;
        out_valid <= out_valid_d;
        out_error <= out_error_d;
        out_sum <= sum_d;
    end
    ternary_dot dut (
        .clk(clk), .resetn(resetn_q),
        .in_valid(in_valid_q), .in_ready(in_ready_d), .in_last(in_last_q),
        .in_activations(activations_q), .in_weights(weights_q),
        .out_ready(out_ready_q), .out_valid(out_valid_d),
        .out_sum(sum_d), .out_error(out_error_d)
    );
endmodule
