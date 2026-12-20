`timescale 1ns / 1ps
// One elastic beat broadcast to independently stalled projection lanes.
// Cancellation retires a failed lane for the remainder of the command; it may
// withdraw that lane's pending beat. Other lanes retain stable data/last.
// Even with all lanes canceled, consume the complete upstream stream to last.
module quantized_activation_fanout #(parameter integer PORTS=4) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic [PORTS-1:0] cmd_enable,cancel_mask,
    input logic ack,
    output logic busy,done,
    input logic [127:0] in_data,
    input logic in_valid,in_last,
    output logic in_ready,
    output logic [127:0] out_data,
    output logic out_last,
    output logic [PORTS-1:0] out_valid,
    input logic [PORTS-1:0] out_ready
);
    logic holding;
    logic [PORTS-1:0] enabled,canceled,delivered,retired;
    wire retire_beat=holding && (&retired);
    assign cmd_ready=resetn && !busy;
    assign out_valid={PORTS{resetn && busy && holding}} & enabled &
                     ~(delivered | canceled | cancel_mask);
    assign retired=delivered | canceled | cancel_mask | ~enabled | (out_valid & out_ready);
    assign in_ready=resetn && busy && (!holding || (retire_beat && !out_last));
    always_ff @(posedge clk) begin
        if(!resetn) begin
            busy<=0;done<=0;holding<=0;enabled<=0;canceled<=0;delivered<=0;
            out_data<=0;out_last<=0;
        end else if(cmd_valid && cmd_ready) begin
            busy<=1;done<=0;holding<=0;enabled<=cmd_enable;canceled<=0;delivered<=0;
        end else if(busy) begin
            canceled<=canceled | cancel_mask;
            delivered<=delivered | (out_valid & out_ready);
            if(retire_beat) begin
                holding<=0;
                if(out_last) begin busy<=0;done<=1;end
            end
            if(in_valid && in_ready) begin
                out_data<=in_data;out_last<=in_last;holding<=1;delivered<=0;
            end
        end else if(ack) done<=0;
    end
endmodule
