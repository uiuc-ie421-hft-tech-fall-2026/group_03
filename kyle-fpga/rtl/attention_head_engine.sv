`timescale 1ns / 1ps
// One rotated Q head plus cached rotated K and V heads -> BF16 attention head.
// All scores, softmax probabilities and weighted-V arithmetic remain in PL.
module attention_head_engine (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,cmd_position,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors,
    input logic [127:0] q_data,k_data,v_data,
    input logic q_valid,q_last,k_valid,k_last,v_valid,v_last,
    output logic q_ready,k_ready,v_ready,
    output logic [127:0] out_data,
    output logic out_valid,out_last,
    input logic out_ready
);
    logic probability_ready,value_ready,probability_busy,value_busy,value_done;
    logic [2:0] probability_errors,value_errors;
    logic [15:0] probability;
    logic probability_valid,probability_last,probability_accept;
    logic descriptor_error,rejected_done;
    wire valid_descriptor=cmd_tokens!=0 && cmd_tokens<=4096 && cmd_position<cmd_tokens;
    wire start=cmd_valid && cmd_ready && valid_descriptor;
    assign cmd_ready=resetn && probability_ready && value_ready;
    assign busy=probability_busy || value_busy;
    assign done=rejected_done || value_done;
    assign errors=descriptor_error ? 3'b001 : probability_errors|value_errors;
    always_ff @(posedge clk) begin
        if (!resetn) begin descriptor_error<=0; rejected_done<=0; end
        else begin
            if (ack) rejected_done<=0;
            if (cmd_valid && cmd_ready) begin
                descriptor_error<=!valid_descriptor; rejected_done<=!valid_descriptor;
            end
        end
    end
    attention_probability_engine probabilities (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(probability_ready),
        .cmd_tokens(cmd_tokens),.cmd_position(cmd_position),.ack(ack),
        .busy(probability_busy),.done(),.errors(probability_errors),
        .q_data(q_data),.k_data(k_data),.q_valid(q_valid),.q_last(q_last),
        .k_valid(k_valid),.k_last(k_last),.q_ready(q_ready),.k_ready(k_ready),
        .out_probability(probability),.out_valid(probability_valid),
        .out_last(probability_last),.out_ready(probability_accept)
    );
    attention_weighted_v values (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(value_ready),
        .cmd_tokens(cmd_tokens),.ack(ack),.busy(value_busy),.done(value_done),.errors(value_errors),
        .p_data(probability),.p_valid(probability_valid),.p_last(probability_last),.p_ready(probability_accept),
        .v_data(v_data),.v_valid(v_valid),.v_last(v_last),.v_ready(v_ready),
        .out_data(out_data),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
endmodule
