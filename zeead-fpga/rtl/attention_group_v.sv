`timescale 1ns / 1ps
// Token-major probability inputs, shared V stream, head-major output vectors.
// Each head retains the accepted FP32 pair/block accumulation order.
module attention_group_v #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4) (
    input logic clk, resetn, cmd_valid, cmd_single,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors,
    input logic [15:0] p_data,
    input logic p_valid,p_last,
    output logic p_ready,
    input logic [127:0] v_data,
    input logic v_valid,v_last,
    output logic v_ready,
    output logic [127:0] out_data,
    output logic [1:0] out_head,
    output logic out_valid,out_last,
    input logic out_ready
);
    logic launch;
    logic [2:0] active_heads;
    logic [HEADS-1:0] active_mask;
    always_comb for(integer h=0;h<HEADS;h++) active_mask[h]=(h<active_heads);
    logic [12:0] tokens,p_token;
    logic [1:0] p_head;
    logic [HEADS-1:0] child_ready,child_done,child_p_ready,child_v_ready,child_valid,child_last;
    logic [2:0] child_errors[HEADS];
    logic [127:0] child_data[HEADS];
    logic [2:0] combined_errors;
    wire shared_v_valid=busy && !launch && v_valid && v_ready;
    initial if(HEADS!=2 && HEADS!=4) $fatal(1,"Grouped V supports two or four queries");
    assign cmd_ready=resetn && !busy;
    assign p_ready=resetn && busy && !launch && p_token<tokens && child_p_ready[p_head];
    assign v_ready=resetn && busy && !launch && (&(child_v_ready | ~active_mask));
    assign out_valid=resetn && busy && !launch && child_valid[out_head];
    assign out_data=child_data[out_head];
    assign out_last=child_last[out_head];
    always_comb begin
        combined_errors=0;
        for(integer h=0;h<HEADS;h++) if(h<active_heads) combined_errors|=child_errors[h];
    end
    for(genvar h=0;h<HEADS;h++) begin: head
        attention_weighted_v #(.DIMENSIONS_PER_ISSUE(WEIGHTED_DIMENSIONS)) values (
            .clk(clk),.resetn(resetn),.cmd_valid(launch && (&child_ready) && active_mask[h]),.cmd_ready(child_ready[h]),
            .cmd_tokens(tokens),.ack(1'b0),.busy(),.done(child_done[h]),.errors(child_errors[h]),
            .p_data(p_data),.p_valid(busy && !launch && p_valid && p_token<tokens && p_head==h),
            .p_last(p_token==tokens-1),.p_ready(child_p_ready[h]),
            .v_data(v_data),.v_valid(shared_v_valid && active_mask[h]),.v_last(v_last),.v_ready(child_v_ready[h]),
            .out_data(child_data[h]),.out_valid(child_valid[h]),.out_last(child_last[h]),
            .out_ready(busy && !launch && out_ready && out_head==h)
        );
    end
    always_ff @(posedge clk) begin
        if(!resetn) begin
            busy<=0;done<=0;errors<=0;launch<=0;active_heads<=HEADS;tokens<=0;p_token<=0;p_head<=0;out_head<=0;
        end else if(cmd_valid && cmd_ready) begin
            active_heads<=cmd_single ? 1 : HEADS;
            done<=0;errors<=0;p_token<=0;p_head<=0;out_head<=0;
            if(cmd_tokens==0 || cmd_tokens>4096) begin done<=1;errors<=1;end
            else begin busy<=1;launch<=1;tokens<=cmd_tokens;end
        end else if(busy) begin
            if(launch) begin
                if(&child_ready) launch<=0;
            end else begin
                errors<=errors|combined_errors;
                if(p_valid && p_ready) begin
                    if(p_head==active_heads-1) begin p_head<=0;p_token<=p_token+1;end
                    else p_head<=p_head+1;
                    if(p_last!=(p_token==tokens-1 && p_head==active_heads-1)) errors<=errors|combined_errors|3'd2;
                end
                if(out_valid && out_ready && out_last) out_head<=out_head==active_heads-1 ? 0 : out_head+1;
                if(&(child_done | ~active_mask)) begin busy<=0;done<=1;end
            end
        end else if(ack) done<=0;
    end
endmodule
