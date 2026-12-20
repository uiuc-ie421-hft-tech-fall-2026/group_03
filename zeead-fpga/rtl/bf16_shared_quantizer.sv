`timescale 1ns / 1ps
// Prepare BF16 activations once, then deliver exact coefficients to each lane.
// Completion includes the broadcast drain, even if every consumer cancels.
module bf16_shared_quantizer #(parameter integer PORTS=4, MAX_COLS=6912) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic [15:0] cmd_cols,
    input logic [PORTS-1:0] cmd_enable,cancel_mask,
    output logic busy,done,
    output logic [2:0] errors,
    input logic [127:0] in_data,
    input logic in_valid,in_last,
    output logic in_ready,
    output logic [127:0] out_data,
    output logic [PORTS-1:0] out_valid,
    output logic out_last,
    input logic [PORTS-1:0] out_ready,
    output logic signed [8:0] out_shift
);
    logic quant_finished;
    logic qready,qdone,qvalid,qlast,qaccept,fready,fdone;
    logic [2:0] qerrors;
    logic [127:0] qdata;
    wire valid_dimensions=cmd_cols!=0 && cmd_cols<=MAX_COLS && cmd_cols[5:0]==0;
    wire start=cmd_valid && cmd_ready && valid_dimensions;
    assign cmd_ready=resetn && !busy && qready && fready;
    bf16_quantizer #(.MAX_COLS(MAX_COLS)) quantizer (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(qready),.cmd_cols(cmd_cols),
        .busy(),.done(qdone),.errors(qerrors),.in_data(in_data),.in_valid(in_valid),
        .in_last(in_last),.in_ready(in_ready),.out_data(qdata),.out_valid(qvalid),
        .out_last(qlast),.out_ready(qaccept),.out_shift(out_shift)
    );
    quantized_activation_fanout #(.PORTS(PORTS)) fanout (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(fready),
        .cmd_enable(cmd_enable),.cancel_mask(cancel_mask),.ack(1'b0),.busy(),.done(fdone),
        .in_data(qdata),.in_valid(qvalid),.in_last(qlast),.in_ready(qaccept),
        .out_data(out_data),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
    always_ff @(posedge clk) begin
        if(!resetn) begin busy<=0;done<=0;errors<=0;quant_finished<=0;end
        else if(cmd_valid && cmd_ready) begin
            quant_finished<=0;busy<=valid_dimensions;done<=!valid_dimensions;errors<=valid_dimensions ? 3'd0 : 3'd1;
        end else if(busy) begin
            errors<=qerrors;
            if(qdone) quant_finished<=1;
            if((quant_finished || qdone) && fdone) begin busy<=0;done<=1;end
        end
    end
endmodule
