`timescale 1ns / 1ps
// Timing fixture only: real launch/capture registers around every DUT path.
module radix3_decode_timing (
    input logic clk,resetn,
    input logic [127:0] in_data,
    input logic in_valid,in_last,out_ready,
    output logic in_ready,out_valid,out_last,out_error,
    output logic [159:0] out_codes
);
    logic rst_q,valid_q,last_q,ready_q;
    logic [127:0] data_q;
    wire ready_d,valid_d,last_d,error_d;
    wire [159:0] codes_d;
    always_ff @(posedge clk) begin
        rst_q<=resetn;data_q<=in_data;valid_q<=in_valid;last_q<=in_last;ready_q<=out_ready;
        in_ready<=ready_d;out_valid<=valid_d;out_last<=last_d;out_error<=error_d;out_codes<=codes_d;
    end
    radix3_decode dut(.clk(clk),.resetn(rst_q),.in_data(data_q),.in_valid(valid_q),.in_last(last_q),
                     .in_ready(ready_d),.out_codes(codes_d),.out_valid(valid_d),.out_last(last_d),
                     .out_error(error_d),.out_ready(ready_q));
endmodule
