`timescale 1ns / 1ps
// Identical registered function boundary for baseline and candidate OOC.
module fp32_pack_round_probe(
    input logic clk,
    input bitnet_fp32_pkg::fp32_shift_round_t shifted,
    output logic [31:0] result
);
    import bitnet_fp32_pkg::*;
    fp32_shift_round_t shifted_q;
    always_ff @(posedge clk) begin
        shifted_q<=shifted;
        result<=fp32_pack_round(shifted_q);
    end
endmodule
