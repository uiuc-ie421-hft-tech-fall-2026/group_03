`timescale 1ns / 1ps
// Resolve ActQuant's reciprocal-then-multiply scale and shared exponent from
// the vector's BF16 absmax. ROM banks preserve subnormal reciprocal rounding
// for exponents 253/254. Values below FP32 1e-5 use the floor bank.
module bf16_quant_params (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [14:0] in_maximum,
    output logic out_valid,
    input logic out_ready,
    output logic [31:0] out_scale,
    output logic signed [8:0] out_shift,
    output logic [7:0] out_bank,
    output logic out_error
);
    (* rom_style="block" *) logic [31:0] scale_rom[0:384];
    initial $readmemh("quant_scale.mem",scale_rom);
    logic [8:0] address;
    logic normal_bank, floor_bank, invalid;
    logic stage_valid, stage_ready, normal_q, error_q;
    logic [7:0] exponent_q, bank_q;
    logic signed [8:0] shift_q;
    logic [31:0] scale_q;
    logic signed [9:0] adjusted_exponent;
    always_comb begin
        invalid=in_maximum[14:7]==255;
        floor_bank=in_maximum<15'h3728 || invalid;
        normal_bank=!floor_bank && in_maximum[14:7]<253;
        if (floor_bank) address=384;
        else if (in_maximum[14:7]==253) address={2'b01,in_maximum[6:0]};
        else if (in_maximum[14:7]==254) address={2'b10,in_maximum[6:0]};
        else address={2'b00,in_maximum[6:0]};
        adjusted_exponent=$signed({2'b0,scale_q[30:23]})+10'sd127-$signed({2'b0,exponent_q});
    end
    assign stage_ready=!out_valid || out_ready;
    assign in_ready=resetn && (!stage_valid || stage_ready);
    // Keep ROM read data free of reset for block-RAM inference.
    always_ff @(posedge clk) if (in_valid && in_ready) scale_q<=scale_rom[address];
    always_ff @(posedge clk) begin
        if (!resetn) begin
            stage_valid<=0; normal_q<=0; error_q<=0; exponent_q<=0; bank_q<=0; shift_q<=0;
            out_valid<=0; out_scale<=0; out_shift<=0; out_bank<=0; out_error<=0;
        end else begin
            if (in_ready) begin
                stage_valid<=in_valid;
                if (in_valid) begin
                    normal_q<=normal_bank; exponent_q<=in_maximum[14:7]; error_q<=invalid;
                    bank_q<=floor_bank ? 8'd128 : {1'b0,in_maximum[6:0]};
                    shift_q<=floor_bank ? -9'sd31 : $signed({1'b0,in_maximum[14:7]})-9'sd141;
                end
            end
            if (stage_ready) begin
                out_valid<=stage_valid;
                if (stage_valid) begin
                    out_scale<=normal_q ? {1'b0,adjusted_exponent[7:0],scale_q[22:0]} : scale_q;
                    out_shift<=shift_q; out_bank<=bank_q; out_error<=error_q;
                end
            end
        end
    end
endmodule
