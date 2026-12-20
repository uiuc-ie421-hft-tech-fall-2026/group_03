`timescale 1ns / 1ps
// Timing fixture only: registers every DUT boundary. Independent registration
// of ready/valid is not a functional stream adapter and is never deployed.
module bf16_shared_timing (
    input logic clk,resetn,in_valid,out_ready,
    input logic [15:0] in_value,
    input logic [7:0] in_maximum_exponent,
    output logic in_ready,out_valid,out_error,
    output logic signed [15:0] out_coefficient
);
    logic resetn_q,valid_q,ready_q,ready_d,valid_d,error_d;
    logic [15:0] value_q;
    logic [7:0] exponent_q;
    logic signed [15:0] coefficient_d;
    always_ff @(posedge clk) begin
        resetn_q<=resetn; valid_q<=in_valid; ready_q<=out_ready;
        value_q<=in_value; exponent_q<=in_maximum_exponent;
        in_ready<=ready_d; out_valid<=valid_d; out_error<=error_d; out_coefficient<=coefficient_d;
    end
    bf16_to_shared dut (
        .clk(clk),.resetn(resetn_q),.in_valid(valid_q),.in_ready(ready_d),
        .in_value(value_q),.in_maximum_exponent(exponent_q),
        .out_ready(ready_q),.out_valid(valid_d),.out_error(error_d),.out_coefficient(coefficient_d)
    );
endmodule
