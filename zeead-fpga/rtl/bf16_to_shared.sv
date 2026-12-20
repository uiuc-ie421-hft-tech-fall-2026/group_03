`timescale 1ns / 1ps
// Exact conversion of quantized BF16 activations to signed int16 coefficients.
// Reconstructed value = coefficient * 2**(maximum_exponent - 127 - 14).
// Nonzero values must be normal and within seven exponents of the maximum.
// Signed zeros both become integer zero. Invalid inputs produce zero + error.
module bf16_to_shared (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [15:0] in_value,
    input logic [7:0] in_maximum_exponent,
    output logic out_valid,
    input logic out_ready,
    output logic signed [15:0] out_coefficient,
    output logic out_error
);
    logic [7:0] exponent;
    logic [8:0] distance;
    logic [14:0] magnitude;
    logic signed [15:0] coefficient;
    logic invalid;
    always_comb begin
        exponent=in_value[14:7];
        distance={1'b0,in_maximum_exponent}-{1'b0,exponent};
        magnitude=0; coefficient=0;
        invalid=in_maximum_exponent==255;
        if (in_value[14:0]!=0) begin
            invalid=invalid || exponent==0 || exponent==255 || distance>7;
            if (!invalid) begin
                magnitude={7'd0,1'b1,in_value[6:0]} << (3'd7-distance[2:0]);
                coefficient=in_value[15] ? -$signed({1'b0,magnitude}) : $signed({1'b0,magnitude});
            end
        end
    end
    assign in_ready=resetn && (!out_valid || out_ready);
    always_ff @(posedge clk) begin
        if (!resetn) begin
            out_valid<=0; out_coefficient<=0; out_error<=0;
        end else if (in_ready) begin
            out_valid<=in_valid;
            if (in_valid) begin out_coefficient<=coefficient; out_error<=invalid; end
        end
    end
endmodule
