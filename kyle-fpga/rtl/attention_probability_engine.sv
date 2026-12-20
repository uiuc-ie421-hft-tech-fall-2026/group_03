`timescale 1ns / 1ps
// Q head + cached K heads -> causally masked BF16 attention probabilities.
// QK and softmax share a command and stream scores entirely inside PL.
module attention_probability_engine (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,cmd_position,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors,
    input logic [127:0] q_data,k_data,
    input logic q_valid,q_last,k_valid,k_last,
    output logic q_ready,k_ready,
    output logic [15:0] out_probability,
    output logic out_valid,out_last,
    input logic out_ready
);
    logic qk_ready,sm_ready,qk_busy,sm_busy,sm_done;
    logic [2:0] qk_errors,sm_errors;
    logic score_valid,score_ready,score_last;
    logic [15:0] score;
    logic descriptor_error,rejected_done;
    wire valid_descriptor=cmd_tokens!=0 && cmd_tokens<=4096 && cmd_position<cmd_tokens;
    wire start=cmd_valid && cmd_ready && valid_descriptor;
    assign cmd_ready=resetn && qk_ready && sm_ready;
    assign busy=qk_busy || sm_busy;
    assign done=rejected_done || sm_done;
    assign errors=descriptor_error ? 3'b001 : qk_errors|sm_errors;
    always_ff @(posedge clk) begin
        if (!resetn) begin descriptor_error<=0; rejected_done<=0; end
        else begin
            if (ack) rejected_done<=0;
            if (cmd_valid && cmd_ready) begin
                descriptor_error<=!valid_descriptor;
                rejected_done<=!valid_descriptor;
            end
        end
    end
    attention_qk_engine qk (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(qk_ready),
        .cmd_tokens(cmd_tokens),.cmd_position(cmd_position),.ack(ack),
        .busy(qk_busy),.done(),.errors(qk_errors),
        .q_data(q_data),.k_data(k_data),.q_valid(q_valid),.q_last(q_last),
        .k_valid(k_valid),.k_last(k_last),.q_ready(q_ready),.k_ready(k_ready),
        .out_score(score),.out_valid(score_valid),.out_last(score_last),.out_ready(score_ready)
    );
    softmax_row_engine softmax (
        .clk(clk),.resetn(resetn),.cmd_valid(start),.cmd_ready(sm_ready),
        .cmd_length(cmd_tokens),.ack(ack),.busy(sm_busy),.done(sm_done),.errors(sm_errors),
        .in_score(score),.in_valid(score_valid),.in_last(score_last),.in_ready(score_ready),
        .out_probability(out_probability),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
endmodule
