`timescale 1ns / 1ps
// Two-entry register slice for one valid/ready channel. Full throughput; both
// out_valid/out_data and in_ready come straight from registers, so neither side's
// logic or wire length reaches the other. Used on every AXI channel of the U55C
// kernel boundary (boards/u55c/vitis/bitnet_u55c.sv), where the HBM interconnect
// sits far from the engines.
module axi_skid #(parameter integer W = 32) (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [W-1:0] in_data,
    output logic out_valid,
    input logic out_ready,
    output logic [W-1:0] out_data
);
    logic [W-1:0] slot [0:1];
    logic [1:0] count;
    logic head;
    wire push = in_valid && in_ready;
    wire pop = out_valid && out_ready;
    assign in_ready = resetn && count != 2'd2;
    assign out_valid = count != 0;
    assign out_data = slot[head];
    always_ff @(posedge clk) begin
        if (push) slot[head ^ count[0]] <= in_data;
        if (!resetn) begin
            count <= 0; head <= 0;
        end else begin
            if (pop) head <= !head;
            count <= count + (push ? 2'd1 : 2'd0) - (pop ? 2'd1 : 2'd0);
        end
    end
endmodule
