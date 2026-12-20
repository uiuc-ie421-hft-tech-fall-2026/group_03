`timescale 1ns / 1ps
// One 128-bit beat -> 80 two-bit ternary codes each clock, with elastic output.
// Eight dual-read ROM banks trade plentiful BRAM for LUT/routing headroom.
module radix3_decode (
    input logic clk, resetn,
    input logic [127:0] in_data,
    input logic in_valid, in_last,
    output logic in_ready,
    output wire [159:0] out_codes,
    output logic out_valid, out_last,
    output wire out_error,
    input logic out_ready
);
    wire [15:0] invalid;
    assign in_ready=resetn && (!out_valid || out_ready);
    assign out_error=|invalid;
    for (genvar bank=0;bank<8;bank++) begin : rom_bank
        (* ram_style="block" *) logic [10:0] table_data[0:255];
        logic [10:0] a,b;
        initial begin
            for (integer value=0;value<256;value++) begin
                table_data[value]=11'b0_0101010101;
                table_data[value][10]=(value>242);
                if (value<243) begin
                    for (integer digit=0;digit<5;digit++)
                        table_data[value][digit*2+:2]=2'((value/(3**digit))%3);
                end
            end
        end
        always_ff @(posedge clk) begin
            // ROM payload is unreset and only consumed with out_valid. Keep
            // global reset off its read enables; valid state still resets.
            if (in_valid && (!out_valid || out_ready)) begin
                a<=table_data[in_data[(bank*2)*8+:8]];
                b<=table_data[in_data[(bank*2+1)*8+:8]];
            end
        end
        assign out_codes[bank*20+:10]=a[9:0];
        assign out_codes[bank*20+10+:10]=b[9:0];
        assign invalid[bank*2]=a[10];
        assign invalid[bank*2+1]=b[10];
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin out_valid<=0;out_last<=0;end
        else if (in_ready) begin out_valid<=in_valid;out_last<=in_last;end
    end
endmodule
