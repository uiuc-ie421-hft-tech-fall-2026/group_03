`timescale 1ns / 1ps
// BF16 score row -> FP32 max/subtract/exp/reduce/reciprocal/multiply -> BF16.
// Sixteen interleaved FP32 lane sums, followed by a half-to-half reduction tree.
module softmax_row_engine (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [12:0] cmd_length,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors, // descriptor, input marker, nonfinite arithmetic
    input logic [15:0] in_score,
    input logic in_valid,in_last,
    output logic in_ready,
    output logic [15:0] out_probability,
    output logic out_valid,out_last,
    input logic out_ready
);
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::fp32_to_bf16;
    localparam integer EXP_ENGINES=2;
    typedef enum logic [4:0] {IDLE,LOAD,READ_SCORE,SUB_PART,SUB_ROUND,EXP_REQ,EXP_WAIT,EXP_RETIRE,
        SUM_PART,SUM_ROUND,TREE_PART,TREE_ADD,TREE_ROUND,DIV_REQ,DIV_WAIT,MUL_READ,MUL_PART,MUL_ROUND,EMIT,ADD_PART,PREPARE_ROUND,FINISH_PREPARE_ROUND,PACK_RESULT,FINISH_ADD,SHIFT_ROUND,MUL_OPERANDS,ALIGN_ADD,MUL_SUM} state_t;
    state_t state,round_state;
    (* ram_style="block" *) logic [15:0] scores[0:4095];
    logic [15:0] score_q,maximum;
    logic [31:0] exp_q,shifted,denominator,reciprocal;
    logic [31:0] sum_a,sum_b;
    logic [31:0] lanes[0:15];
    logic [12:0] length,index;
    logic [12:0] batch_start;
    logic [1:0] dispatch_slot,retire_slot;
    logic [2:0] batch_count;
    logic [3:0] retire_lane;
    logic [31:0] retired_value;
    logic [3:0] tree_index,half;
    logic poison;
    fp32_partial_t partial;
    fp32_round_leading_t classified;
    fp32_round_input_t prepared;
    fp32_add_input_t aligned;
    fp32_add_ordered_t ordered;
    fp32_mul_split_t multiply_split;
    fp32_shift_round_t shifted_round;
    logic [31:0] multiply_a;
    logic [31:0] probability_fp32;
    wire [31:0] rounded=fp32_pack_round(shifted_round);
    logic exp_ready,exp_valid,exp_error,divide_ready,divide_valid;
    logic [EXP_ENGINES-1:0] exp_ready_lane,exp_valid_lane,exp_error_lane;
    logic [31:0] exp_value_lane[0:EXP_ENGINES-1];
    logic [31:0] exp_value,divide_value;
    // A batch has at most two scores. Each engine holds its completed result
    // until that score's turn to enter the original ordered sum path.
    for (genvar engine=0;engine<EXP_ENGINES;engine++) begin : exponentials
        fp32_exp_negative exponential (
            .clk(clk),.resetn(resetn),
            .in_valid(state==EXP_REQ && dispatch_slot==2'(engine)),
            .in_ready(exp_ready_lane[engine]),.in_value(shifted),
            .out_valid(exp_valid_lane[engine]),
            .out_ready(state==EXP_WAIT && retire_slot==2'(engine)),
            .out_value(exp_value_lane[engine]),.out_error(exp_error_lane[engine])
        );
    end
    assign exp_ready=exp_ready_lane[dispatch_slot];
    assign exp_valid=exp_valid_lane[retire_slot];
    assign exp_error=exp_error_lane[retire_slot];
    assign exp_value=exp_value_lane[retire_slot];
    fp32_divide divider (
        .clk(clk),.resetn(resetn),.in_valid(state==DIV_REQ),.in_ready(divide_ready),
        .in_a(32'h3f800000),.in_b(denominator),.out_valid(divide_valid),.out_value(divide_value)
    );
    // Preserve the synchronous RAM boundary when the multiplier is optimized.
    (* keep_hierarchy="yes" *) softmax_exponential_buffer exp_buffer (
        .clk(clk), .write_enable(resetn && state==EXP_RETIRE),
        .address(index[11:0]), .write_data(retired_value), .read_data(exp_q)
    );
    function automatic logic greater(input logic [15:0] a,b);
        if (a[15]!=b[15]) greater=!a[15];
        else greater=a[15] ? a[14:0]<b[14:0] : a[14:0]>b[14:0];
    endfunction
    assign cmd_ready=resetn && state==IDLE;
    assign in_ready=resetn && state==LOAD;
    assign out_valid=resetn && state==EMIT;
    assign out_last=index==length-1;
    // Synchronous reads preserve block-RAM inference. Contents are overwritten
    // for every command; reset never needs to clear either memory.
    always_ff @(posedge clk) begin
        score_q<=scores[index[11:0]];
        if (resetn && state==LOAD && in_valid) scores[index[11:0]]<=in_score;
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; poison<=0;
            length<=0; index<=0; maximum<=16'hff7f; shifted<=0;
            batch_start<=0; dispatch_slot<=0; retire_slot<=0; batch_count<=0;
            retire_lane<=0; retired_value<=0;
            sum_a<=0; sum_b<=0; denominator<=0; reciprocal<=0; tree_index<=0; half<=0; out_probability<=0;
            for (integer i=0;i<16;i++) lanes[i]<=0;
            ordered<='0; multiply_split<='0;
        end else begin
            if (ack) done<=0;
            case(state)
                IDLE: if (cmd_valid) begin
                    done<=0; errors<=0; poison<=0; index<=0; maximum<=16'hff7f;
                    batch_start<=0; dispatch_slot<=0; retire_slot<=0; batch_count<=0;
                    for (integer i=0;i<16;i++) lanes[i]<=0;
                    if (cmd_length==0 || cmd_length>4096) begin done<=1; errors<=1; end
                    else begin length<=cmd_length; busy<=1; state<=LOAD; end
                end
                LOAD: if (in_valid) begin
                    if (in_last!=(index==length-1)) errors[1]<=1;
                    if (in_score[14:7]==255) begin errors[2]<=1; poison<=1; end
                    else if (greater(in_score,maximum)) maximum<=in_score;
                    if (index==length-1) begin index<=0; state<=READ_SCORE; end
                    else index<=index+1;
                end
                READ_SCORE: if (poison) begin out_probability<=16'h7fc0; state<=EMIT; end
                            else state<=SUB_PART;
                SUB_PART: begin
                    sum_a<={score_q,16'd0}; sum_b<={~maximum[15],maximum[14:0],16'd0};
                    round_state<=SUB_ROUND; state<=ADD_PART;
                end
                SUB_ROUND: begin shifted<=rounded; state<=EXP_REQ; end
                EXP_REQ: if (exp_ready) begin
                    if (dispatch_slot==EXP_ENGINES-1 || index==length-1) begin
                        batch_count<={1'b0,dispatch_slot}+3'd1;
                        retire_slot<=0; index<=batch_start; state<=EXP_WAIT;
                    end else begin
                        dispatch_slot<=dispatch_slot+1'b1;
                        index<=index+1'b1; state<=READ_SCORE;
                    end
                end
                EXP_WAIT: if (exp_valid) begin
                    if (exp_error || exp_value[30:23]==255) errors[2]<=1;
                    retired_value<=exp_value;
                    retire_lane<=index[3:0];
                    state<=EXP_RETIRE;
                end
                EXP_RETIRE: begin
                    sum_a<=lanes[retire_lane]; sum_b<=retired_value;
                    state<=SUM_PART;
                end
                SUM_PART: begin ordered<=fp32_order_add(sum_a,sum_b); round_state<=SUM_ROUND; state<=ALIGN_ADD; end
                SUM_ROUND: begin
                    lanes[retire_lane]<=rounded;
                    if (index==length-1) begin tree_index<=0; half<=8; state<=TREE_PART; end
                    else if ({1'b0,retire_slot}+3'd1<batch_count) begin
                        retire_slot<=retire_slot+1'b1;
                        index<=index+1'b1; state<=EXP_WAIT;
                    end else begin
                        batch_start<=index+1'b1;
                        dispatch_slot<=0;
                        index<=index+1'b1; state<=READ_SCORE;
                    end
                end
                TREE_PART: begin
                    sum_a<=lanes[tree_index]; sum_b<=lanes[tree_index+half];
                    state<=TREE_ADD;
                end
                TREE_ADD: begin ordered<=fp32_order_add(sum_a,sum_b); round_state<=TREE_ROUND; state<=ALIGN_ADD; end
                TREE_ROUND: begin
                    lanes[tree_index]<=rounded;
                    if (half==1) begin
                        denominator<=rounded; index<=0; state<=DIV_REQ;
                        if (rounded[30:23]==255 || rounded[30:0]==0) errors[2]<=1;
                    end else begin
                        if (tree_index==half-1) begin tree_index<=0; half<=half>>1; end
                        else tree_index<=tree_index+1;
                        state<=TREE_PART;
                    end
                end
                DIV_REQ: if (divide_ready) state<=DIV_WAIT;
                DIV_WAIT: if (divide_valid) begin
                    reciprocal<=divide_value;
                    if (divide_value[30:23]==255) errors[2]<=1;
                    state<=MUL_READ;
                end
                MUL_READ: state<=MUL_OPERANDS;
                MUL_OPERANDS: begin multiply_a<=exp_q; state<=MUL_PART; end
                MUL_PART: begin
                    multiply_split<=fp32_split_mul_partial(multiply_a,reciprocal);
                    round_state<=MUL_ROUND; state<=MUL_SUM;
                end
                MUL_SUM: begin partial<=fp32_finish_split_mul(multiply_split); state<=PREPARE_ROUND; end
                ADD_PART: begin ordered<=fp32_order_add(sum_a,sum_b); state<=ALIGN_ADD; end
                ALIGN_ADD: begin aligned<=fp32_align_add(ordered); state<=FINISH_ADD; end
                FINISH_ADD: begin partial<=fp32_finish_add(aligned); state<=PREPARE_ROUND; end
                PREPARE_ROUND: begin classified<=fp32_classify_round(partial); state<=FINISH_PREPARE_ROUND; end
                FINISH_PREPARE_ROUND: begin prepared<=fp32_finish_prepare_round(classified); state<=SHIFT_ROUND; end
                SHIFT_ROUND: begin shifted_round<=fp32_shift_round(prepared); state<=round_state; end
                MUL_ROUND: begin
                    probability_fp32<=rounded;
                    if (rounded[30:23]==255) errors[2]<=1;
                    state<=PACK_RESULT;
                end
                PACK_RESULT: begin out_probability<=fp32_to_bf16(probability_fp32); state<=EMIT; end
                EMIT: if (out_ready) begin
                    if (index==length-1) begin busy<=0; done<=1; state<=IDLE; end
                    else begin index<=index+1; if (!poison) state<=MUL_READ; end
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule

module softmax_exponential_buffer (
    input logic clk,write_enable,
    input logic [11:0] address,
    input logic [31:0] write_data,
    output logic [31:0] read_data
);
    (* ram_style="block" *) logic [31:0] memory[0:4095];
    always_ff @(posedge clk) begin
        read_data<=memory[address];
        if(write_enable) memory[address]<=write_data;
    end
endmodule
