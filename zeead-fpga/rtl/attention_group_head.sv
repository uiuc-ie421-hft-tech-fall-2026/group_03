`timescale 1ns / 1ps
// Complete grouped attention: one K/V stream, exact per-query softmax and V.
// Softmax is time-shared; synchronous score/probability banks retain each head.
module attention_group_head #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4, QUERY_LUTRAM=0) (
    input logic clk,resetn,cmd_valid,cmd_single,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,cmd_position,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors,
    input logic [127:0] q_data,k_data,v_data,
    input logic q_valid,q_last,k_valid,k_last,v_valid,v_last,
    output logic q_ready,k_ready,v_ready,
    output logic [127:0] out_data,
    output logic [1:0] out_head,
    output logic out_valid,out_last,
    input logic out_ready
);
    typedef enum logic [3:0] {IDLE,QK_START,QK_RUN,SM_START,SM_READ,SM_SEND,SM_WAIT,
        V_START,P_READ,P_SEND,V_WAIT} state_t;
    state_t state;
    logic single_mode;
    wire [2:0] active_heads=single_mode ? 3'd1 : 3'(HEADS);
    logic [12:0] tokens,position,score_token,read_index,sm_out_index,p_index;
    logic [1:0] sm_head,p_head;
    logic qk_ready,qk_done,score_valid,score_last;
    logic [2:0] qk_errors,sm_errors,v_errors;
    logic [1:0] score_head;
    logic [15:0] score,score_q[HEADS],probability_q[HEADS];
    logic sm_ready,sm_done,sm_in_ready,sm_out_valid,sm_out_last;
    logic [15:0] sm_probability;
    logic v_cmd_ready,v_done,v_p_ready;
    wire v_p_valid=state==P_SEND;
    wire [15:0] v_probability=probability_q[p_head];
    wire v_p_last=p_index==tokens-1 && p_head==active_heads-1;
    assign cmd_ready=resetn && state==IDLE;
    for(genvar h=0;h<HEADS;h++) begin: bank
        (* ram_style="block" *) logic [15:0] scores[4096];
        (* ram_style="block" *) logic [15:0] probabilities[4096];
        always_ff @(posedge clk) begin
            score_q[h]<=scores[read_index[11:0]];
            probability_q[h]<=probabilities[p_index[11:0]];
            if(resetn && state==QK_RUN && score_valid && score_head==h)
                scores[score_token[11:0]]<=score;
            if(resetn && state==SM_WAIT && sm_out_valid && sm_head==h)
                probabilities[sm_out_index[11:0]]<=sm_probability;
        end
    end
    attention_group_qk #(.HEADS(HEADS),.QUERY_LUTRAM(QUERY_LUTRAM)) qk (
        .clk(clk),.resetn(resetn),.cmd_single(single_mode),.cmd_valid(state==QK_START),.cmd_ready(qk_ready),
        .cmd_tokens(tokens),.cmd_position(position),.ack(1'b0),.busy(),.done(qk_done),.errors(qk_errors),
        .q_data(q_data),.q_valid(q_valid && state==QK_RUN),.q_last(q_last),.q_ready(q_ready),
        .k_data(k_data),.k_valid(k_valid && state==QK_RUN),.k_last(k_last),.k_ready(k_ready),
        .out_score(score),.out_head(score_head),.out_valid(score_valid),.out_last(score_last),.out_ready(state==QK_RUN)
    );
    softmax_row_engine softmax (
        .clk(clk),.resetn(resetn),.cmd_valid(state==SM_START),.cmd_ready(sm_ready),.cmd_length(tokens),
        .ack(1'b0),.busy(),.done(sm_done),.errors(sm_errors),
        .in_score(score_q[sm_head]),.in_valid(state==SM_SEND),.in_last(read_index==tokens-1),.in_ready(sm_in_ready),
        .out_probability(sm_probability),.out_valid(sm_out_valid),.out_last(sm_out_last),.out_ready(state==SM_WAIT)
    );
    attention_group_v #(.HEADS(HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS)) values (
        .clk(clk),.resetn(resetn),.cmd_single(single_mode),.cmd_valid(state==V_START),.cmd_ready(v_cmd_ready),.cmd_tokens(tokens),
        .ack(1'b0),.busy(),.done(v_done),.errors(v_errors),
        .p_data(v_probability),.p_valid(v_p_valid),.p_last(v_p_last),.p_ready(v_p_ready),
        .v_data(v_data),.v_valid(v_valid),.v_last(v_last),.v_ready(v_ready),
        .out_data(out_data),.out_head(out_head),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE;single_mode<=0;busy<=0;done<=0;errors<=0;tokens<=0;position<=0;score_token<=0;
            read_index<=0;sm_out_index<=0;p_index<=0;sm_head<=0;p_head<=0;
        end else begin
            if(ack && state==IDLE) done<=0;
            case(state)
                IDLE: if(cmd_valid) begin
                    single_mode<=cmd_single;
                    done<=0;errors<=0;score_token<=0;read_index<=0;sm_out_index<=0;p_index<=0;sm_head<=0;p_head<=0;
                    if(cmd_tokens==0 || cmd_tokens>4096 || cmd_position>=cmd_tokens) begin done<=1;errors<=1;end
                    else begin tokens<=cmd_tokens;position<=cmd_position;busy<=1;state<=QK_START;end
                end
                QK_START: if(qk_ready) state<=QK_RUN;
                QK_RUN: begin
                    if(score_valid && score_head==active_heads-1) score_token<=score_token+1;
                    if(qk_done) begin errors<=errors|qk_errors;state<=SM_START;end
                end
                SM_START: if(sm_ready) state<=SM_READ;
                SM_READ: state<=SM_SEND;
                SM_SEND: if(sm_in_ready) begin
                    if(read_index==tokens-1) state<=SM_WAIT;
                    else begin read_index<=read_index+1;state<=SM_READ;end
                end
                SM_WAIT: begin
                    if(sm_out_valid) sm_out_index<=sm_out_index+1;
                    if(sm_done) begin
                        errors<=errors|sm_errors;
                        if(sm_head==active_heads-1) state<=V_START;
                        else begin sm_head<=sm_head+1;read_index<=0;sm_out_index<=0;state<=SM_START;end
                    end
                end
                V_START: if(v_cmd_ready) state<=P_READ;
                P_READ: state<=P_SEND;
                P_SEND: if(v_p_ready) begin
                    if(v_p_last) state<=V_WAIT;
                    else begin
                        if(p_head==active_heads-1) begin p_head<=0;p_index<=p_index+1;end
                        else p_head<=p_head+1;
                        state<=P_READ;
                    end
                end
                V_WAIT: if(v_done) begin errors<=errors|v_errors;busy<=0;done<=1;state<=IDLE;end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
