`timescale 1ns / 1ps
// Query-head-major Q input, one shared K stream, token-major tagged scores.
// Each child retains the accepted FP32 operation order and BF16 boundaries.
module attention_group_qk #(parameter integer HEADS=2, QUERY_LUTRAM=0) (
    input logic clk, resetn, cmd_valid, cmd_single,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens, cmd_position,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors,
    input logic [127:0] q_data, k_data,
    input logic q_valid, q_last, k_valid, k_last,
    output logic q_ready, k_ready,
    output logic [15:0] out_score,
    output logic [1:0] out_head,
    output logic out_valid, out_last,
    input logic out_ready
);
    logic launch;
    logic [2:0] active_heads;
    logic [HEADS-1:0] active_mask;
    always_comb for(integer h=0;h<HEADS;h++) active_mask[h]=(h<active_heads);
    logic [12:0] tokens, position;
    logic [6:0] q_count;
    logic [HEADS-1:0] child_ready,child_done,child_q_ready,child_k_ready,child_valid,child_last;
    logic [2:0] child_errors[HEADS];
    logic [15:0] child_score[HEADS];
    logic [2:0] combined_errors;
    wire shared_k_valid=busy && !launch && k_valid && k_ready;
    initial if(HEADS!=2 && HEADS!=4) $fatal(1,"Grouped QK supports two or four queries");
    assign cmd_ready=resetn && !busy;
    assign q_ready=resetn && busy && !launch && q_count<active_heads*16 && child_q_ready[q_count>>4];
    assign k_ready=resetn && busy && !launch && (&(child_k_ready | ~active_mask));
    assign out_valid=resetn && busy && !launch && child_valid[out_head];
    assign out_score=child_score[out_head];
    assign out_last=child_last[out_head];
    always_comb begin
        combined_errors=0;
        for(integer h=0;h<HEADS;h++) if(h<active_heads) combined_errors|=child_errors[h];
    end
    for(genvar h=0;h<HEADS;h++) begin: head
        attention_qk_engine #(.QUERY_LUTRAM(QUERY_LUTRAM)) qk (
            .clk(clk),.resetn(resetn),.cmd_valid(launch && (&child_ready) && active_mask[h]),.cmd_ready(child_ready[h]),
            .cmd_tokens(tokens),.cmd_position(position),.ack(1'b0),.busy(),.done(child_done[h]),.errors(child_errors[h]),
            .q_data(q_data),.q_valid(busy && !launch && q_valid && q_count<active_heads*16 && (q_count>>4)==h),
            .q_last(q_count[3:0]==15),.q_ready(child_q_ready[h]),
            .k_data(k_data),.k_valid(shared_k_valid && active_mask[h]),.k_last(k_last),.k_ready(child_k_ready[h]),
            .out_score(child_score[h]),.out_valid(child_valid[h]),.out_last(child_last[h]),
            .out_ready(busy && !launch && out_ready && out_head==h)
        );
    end
    always_ff @(posedge clk) begin
        if(!resetn) begin
            busy<=0;done<=0;errors<=0;launch<=0;active_heads<=HEADS;tokens<=0;position<=0;q_count<=0;out_head<=0;
        end else if(cmd_valid && cmd_ready) begin
            active_heads<=cmd_single ? 1 : HEADS;
            done<=0;errors<=0;q_count<=0;out_head<=0;
            if(cmd_tokens==0 || cmd_tokens>4096 || cmd_position>=cmd_tokens) begin
                done<=1;errors<=1;
            end else begin busy<=1;launch<=1;tokens<=cmd_tokens;position<=cmd_position;end
        end else if(busy) begin
            if(launch) begin
                if(&child_ready) launch<=0;
            end else begin
                errors<=errors|combined_errors;
                if(q_valid && q_ready) begin
                    q_count<=q_count+1;
                    if(q_last!=(q_count==active_heads*16-1)) errors<=errors|combined_errors|3'd2;
                end
                if(out_valid && out_ready) out_head<=out_head==active_heads-1 ? 0 : out_head+1;
                if(&(child_done | ~active_mask)) begin busy<=0;done<=1;end
            end
        end else if(ack) done<=0;
    end
endmodule
