`timescale 1ns / 1ps
// Pinned CPU RMSNorm square reduction: eight lanes, four interleaved streams,
// sixteen-row chunks. Input is already squared FP32, in scalar memory order.
// The caller supplies 8..6912 elements, a multiple of eight. At this bound
// two cascade banks suffice (fewer than 256 four-vector rows).
module fp32_cascade_sum (
    input logic clk, resetn,
    input logic start,
    input logic [15:0] length,
    output logic busy, done,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_value,
    output logic [31:0] total
);
    import bitnet_fp32_pkg::*;
    typedef enum logic [4:0] {IDLE, BODY_INPUT, INPUT_VALUE, INPUT_ROUND,
        FLUSH_ALIGN, FLUSH_ROUND, MERGE_ALIGN, MERGE_ROUND,
        COMBINE_ALIGN, COMBINE_ROUND, SUM_ALIGN, SUM_ROUND, ADD, ALIGN, PREPARE_ROUND, FINISH_ADD, SHIFT_ROUND} state_t;
    state_t state, round_state;
    logic [31:0] low [0:31], high [0:31];
    logic [15:0] count, issued, size, body;
    logic [5:0] body_valid;
    logic [4:0] body_destination [0:5];
    logic [4:0] cursor, destination;
    logic [1:0] stream;
    fp32_partial_t partial;
    fp32_round_input_t prepared;
    fp32_add_input_t aligned;
    fp32_add_ordered_t ordered;
    fp32_shift_round_t shifted;
    wire [4:0] input_destination=count<body ? count[4:0] : {2'b0,count[2:0]};
    logic [31:0] add_a, add_b, operand_a, operand_b;
    always_comb begin
        add_a=low[cursor]; add_b=high[cursor];
        case (state)
            BODY_INPUT: begin add_a=low[issued[4:0]]; add_b=in_value; end
            INPUT_VALUE: begin add_a=low[input_destination]; add_b=in_value; end
            FLUSH_ALIGN: begin add_a=high[cursor]; add_b=low[cursor]; end
            COMBINE_ALIGN: add_b=low[{stream,cursor[2:0]}];
            SUM_ALIGN: begin add_a=total; add_b=low[cursor]; end
            default: ;
        endcase
    end
    // A 512-element chunk must drain before the existing serial high-bank
    // flush. Within the chunk, 32 independent destinations hide seven stages.
    assign in_ready=resetn && (state==INPUT_VALUE ||
        (state==BODY_INPUT && issued<body &&
         (issued[8:0]!=0 || issued==count)));

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; total<=0;
            count<=0; issued<=0; size<=0; body<=0; cursor<=0; destination<=0; stream<=1;
            body_valid<=0;
            partial<=fp32_special(32'd0);
            operand_a<=0; operand_b<=0; round_state<=IDLE;
            for (integer i=0;i<32;i=i+1) begin low[i]<=0; high[i]<=0; end
        end else if (start && !busy) begin
            size<=length; body<={length[15:5],5'b0}; count<=0; issued<=0; body_valid<=0;
            cursor<=0; stream<=1; total<=0; done<=0; busy<=1;
            for (integer i=0;i<32;i=i+1) begin low[i]<=0; high[i]<=0; end
            state<=length<32 ? MERGE_ALIGN : BODY_INPUT;
        end else case (state)
            BODY_INPUT: begin
                body_valid<={body_valid[4:0],in_valid && in_ready};
                if(in_valid && in_ready) begin
                    operand_a<=add_a; operand_b<=add_b;
                    body_destination[0]<=issued[4:0]; issued<=issued+1;
                end
                if(body_valid[0]) begin
                    ordered<=fp32_order_add(operand_a,operand_b);
                    body_destination[1]<=body_destination[0];
                end
                if(body_valid[1]) begin
                    aligned<=fp32_align_add(ordered);
                    body_destination[2]<=body_destination[1];
                end
                if(body_valid[2]) begin
                    partial<=fp32_finish_add(aligned);
                    body_destination[3]<=body_destination[2];
                end
                if(body_valid[3]) begin
                    prepared<=fp32_prepare_round(partial);
                    body_destination[4]<=body_destination[3];
                end
                if(body_valid[4]) begin
                    shifted<=fp32_shift_round(prepared);
                    body_destination[5]<=body_destination[4];
                end
                if(body_valid[5]) begin
                    low[body_destination[5]]<=fp32_pack_round(shifted);
                    count<=count+1; cursor<=0;
                    if(count[8:0]==511) state<=FLUSH_ALIGN;
                    else if(count+1==body) state<=MERGE_ALIGN;
                end
            end
            INPUT_VALUE: if (in_valid) begin
                operand_a<=add_a; operand_b<=add_b;
                destination<=input_destination; round_state<=INPUT_ROUND; state<=ADD;
            end
            // Keep array selection / index comparison out of the FP32 adder.
            // An extra cycle preserves the original floating-point sum order.
            ADD: begin ordered<=fp32_order_add(operand_a,operand_b); state<=ALIGN; end
            ALIGN: begin aligned<=fp32_align_add(ordered); state<=FINISH_ADD; end
            FINISH_ADD: begin partial<=fp32_finish_add(aligned); state<=PREPARE_ROUND; end
            PREPARE_ROUND: begin prepared<=fp32_prepare_round(partial); state<=SHIFT_ROUND; end
            SHIFT_ROUND: begin shifted<=fp32_shift_round(prepared); state<=round_state; end
            INPUT_ROUND: begin
                low[destination]<=fp32_pack_round(shifted); count<=count+1;
                cursor<=0;
                if (count<body && count[8:0]==511) state<=FLUSH_ALIGN;
                else if (count+1==body) state<=MERGE_ALIGN;
                else if (count+1==size) state<=COMBINE_ALIGN;
                else state<=INPUT_VALUE;
            end
            FLUSH_ALIGN: begin
                operand_a<=add_a; operand_b<=add_b; round_state<=FLUSH_ROUND; state<=ADD;
            end
            FLUSH_ROUND: begin
                high[cursor]<=fp32_pack_round(shifted); low[cursor]<=0;
                cursor<=cursor+1;
                if (cursor==31) state<=count==body ? MERGE_ALIGN : BODY_INPUT;
                else state<=FLUSH_ALIGN;
            end
            MERGE_ALIGN: begin
                operand_a<=add_a; operand_b<=add_b; round_state<=MERGE_ROUND; state<=ADD;
            end
            MERGE_ROUND: begin
                low[cursor]<=fp32_pack_round(shifted); cursor<=cursor+1;
                if (cursor==31) state<=count==size ? COMBINE_ALIGN : INPUT_VALUE;
                else state<=MERGE_ALIGN;
            end
            COMBINE_ALIGN: begin
                operand_a<=add_a; operand_b<=add_b;
                round_state<=COMBINE_ROUND; state<=ADD;
            end
            COMBINE_ROUND: begin
                low[cursor]<=fp32_pack_round(shifted);
                if (stream==3) begin
                    stream<=1; cursor<=cursor==7 ? 5'd0 : cursor+1;
                    state<=cursor==7 ? SUM_ALIGN : COMBINE_ALIGN;
                end else begin stream<=stream+1; state<=COMBINE_ALIGN; end
            end
            SUM_ALIGN: begin
                operand_a<=add_a; operand_b<=add_b; round_state<=SUM_ROUND; state<=ADD;
            end
            SUM_ROUND: begin
                total<=fp32_pack_round(shifted); cursor<=cursor+1;
                if (cursor==7) begin done<=1; busy<=0; state<=IDLE; end
                else state<=SUM_ALIGN;
            end
            default: ;
        endcase
    end
endmodule
