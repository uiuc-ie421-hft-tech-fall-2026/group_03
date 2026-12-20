`timescale 1ns / 1ps
// One BF16 probability per cached V head, 128 BF16 dimensions per head.
// FP32 sums: reversed adjacent pairs within 512-token blocks, then block totals.
// Results round to BF16 once, matching the validated CPU weighted-V contract.
// DIMENSIONS_PER_ISSUE: independent dimensions per issue, 4 (shipped) or 8
// (Kyle's performance-attention-eight, d8127d8, ported onto the pipelined core).
// Each bank keeps the same token order and block merges, so results are identical.
module attention_weighted_v #(parameter integer DIMENSIONS_PER_ISSUE=4) (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors,
    input logic [15:0] p_data,
    input logic p_valid,p_last,
    output logic p_ready,
    input logic [127:0] v_data,
    input logic v_valid,v_last,
    output logic v_ready,
    output logic [127:0] out_data,
    output logic out_valid,out_last,
    input logic out_ready
);
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::fp32_to_bf16;
    typedef enum logic [4:0] {IDLE,PROBABILITY,LOAD_V,ISSUE,DRAIN,REPLAY_LOAD,
        MERGE_READ,MERGE_ISSUE,MERGE_ADD,MERGE_ALIGN,MERGE_FINISH_ADD,MERGE_NORMALIZE,
        MERGE_SHIFT,MERGE_WRITE,READ_OUT,REGISTER_TOTAL,CONVERT,PACK,EMIT} state_t;
    state_t state;
    logic [12:0] tokens,token;
    logic [15:0] probability;
    logic [15:0] saved_probability;
    logic replaying;
    (* ram_style="distributed" *) logic [127:0] saved_words[0:15];
    logic [127:0] word;
    logic [3:0] beat;
    localparam integer GROUPS_PER_WORD=8/DIMENSIONS_PER_ISSUE;
    localparam integer BANK_DEPTH=128/DIMENSIONS_PER_ISSUE;
    localparam integer ADDRESS_BITS=$clog2(BANK_DEPTH);
    initial if (DIMENSIONS_PER_ISSUE!=4 && DIMENSIONS_PER_ISSUE!=8)
        $fatal(1,"Weighted V supports four or eight independent dimensions per issue");
    logic word_group;
    logic [ADDRESS_BITS-1:0] output_group;
    // Written so that at four dimensions every expression folds to the original
    // (KV260) text: element={beat,word_group}, the word-group toggle and output_group[0].
    wire [ADDRESS_BITS-1:0] element;
    if (GROUPS_PER_WORD==2) begin: two_groups
        assign element={beat,word_group};
    end else begin: one_group
        assign element=beat;
    end
    wire issue=state==ISSUE;
    logic [8:0] valid;
    logic [ADDRESS_BITS-1:0] address0,address1,address2,address3,address4,address5,address6,address7,address8;
    logic first;
    wire [DIMENSIONS_PER_ISSUE-1:0] arithmetic_bad;
    wire [15:0] rounded_output[0:DIMENSIONS_PER_ISSUE-1];
    // A bank owns dimensions b, b+DIMENSIONS_PER_ISSUE, ... . Token order and block
    // boundaries are unchanged within each bank; only independent dimensions overlap.
    for (genvar b=0;b<DIMENSIONS_PER_ISSUE;b++) begin: bank
        (* ram_style="block" *) logic [31:0] accumulators[0:BANK_DEPTH-1];
        (* ram_style="block" *) logic [31:0] totals[0:BANK_DEPTH-1];
        logic [31:0] accumulator_read,total_read,total_operand,previous,previous_delayed,previous_for_add,product;
        fp32_partial_t product_partial,sum_partial;
        fp32_add_ordered_t sum_ordered;
        fp32_add_input_t sum_aligned;
        fp32_round_input_t product_round,sum_round;
        fp32_shift_round_t product_shift,sum_shift;
        wire [31:0] rounded_product=fp32_pack_round(product_shift);
        wire [31:0] rounded_sum=fp32_pack_round(sum_shift);
        logic [15:0] converted_output;
        assign rounded_output[b]=converted_output;
        assign arithmetic_bad[b]=(valid[3] && product[30:23]==255) ||
            ((valid[8] || state==MERGE_WRITE) && rounded_sum[30:23]==255) ||
            (state==PACK && rounded_output[b][14:7]==255);
        always_ff @(posedge clk) begin
            accumulator_read<=accumulators[state==MERGE_READ ? output_group : element];
            total_read<=totals[output_group];
            if (resetn && valid[8]) accumulators[address8]<=rounded_sum;
            if (resetn && state==MERGE_WRITE) totals[output_group]<=rounded_sum;
        end
        always_ff @(posedge clk) begin
            if (!resetn) begin
                previous<=0; previous_delayed<=0; previous_for_add<=0; product<=0;
                total_operand<=0; converted_output<=0;
            end
            else begin
                if (issue) product_partial<=bf16_mul_partial(probability,
                    word[(word_group*DIMENSIONS_PER_ISSUE+b)*16+:16]);
                if (valid[0]) begin
                    product_round<=fp32_prepare_round(product_partial);
                    previous<=first ? 32'd0 : accumulator_read;
                end
                if (valid[1]) begin
                    product_shift<=fp32_shift_round(product_round);
                    previous_delayed<=previous;
                end
                if (valid[2]) begin product<=rounded_product; previous_for_add<=previous_delayed; end
                // The normal pipeline has drained before MERGE_ISSUE. Reuse
                // its registered operands and the same FP32 add/round path.
                if (state==MERGE_ISSUE) begin
                    product<=accumulator_read;
                    previous_for_add<=token<512 ? 32'd0 : total_read;
                end
                if (valid[3] || state==MERGE_ADD)
                    sum_ordered<=fp32_order_add(previous_for_add,product);
                if (valid[4] || state==MERGE_ALIGN)
                    sum_aligned<=fp32_align_add(sum_ordered);
                if (valid[5] || state==MERGE_FINISH_ADD)
                    sum_partial<=fp32_finish_add(sum_aligned);
                if (valid[6] || state==MERGE_NORMALIZE)
                    sum_round<=fp32_prepare_round(sum_partial);
                if (valid[7] || state==MERGE_SHIFT)
                    sum_shift<=fp32_shift_round(sum_round);
                if (state==REGISTER_TOTAL) total_operand<=total_read;
                if (state==CONVERT) converted_output<=fp32_to_bf16(total_operand);
            end
        end
    end
    wire save_token=!token[0] && token!=tokens-1;
    assign cmd_ready=resetn && state==IDLE;
    assign p_ready=resetn && state==PROBABILITY;
    assign v_ready=resetn && state==LOAD_V;
    assign out_valid=resetn && state==EMIT;
    assign out_last=output_group==BANK_DEPTH-1;
    always_ff @(posedge clk) begin
        if (resetn && state==LOAD_V && v_valid && save_token) saved_words[beat]<=v_data;
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; tokens<=0; token<=0;
            probability<=0; word<=0; beat<=0; word_group<=0; output_group<=0;
            saved_probability<=0; replaying<=0;
            valid<=0; address0<=0; address1<=0; address2<=0; address3<=0;
            address4<=0; address5<=0; address6<=0; address7<=0; address8<=0; first<=0;
            out_data<=0;
        end else begin
            if (ack) done<=0;
            valid<={valid[7:0],issue};
            if (issue) begin
                address0<=element;
                first<=!replaying && (token[8:0]==0 || token[8:0]==1);
            end
            if (valid[0]) address1<=address0;
            if (valid[1]) address2<=address1;
            if (valid[2]) address3<=address2;
            if (valid[3]) address4<=address3;
            if (valid[4]) address5<=address4;
            if (valid[5]) address6<=address5;
            if (valid[6]) address7<=address6;
            if (valid[7]) address8<=address7;
            if (|arithmetic_bad) errors[2]<=1;
            case(state)
                IDLE: if (cmd_valid) begin
                    done<=0; errors<=0; token<=0; beat<=0; word_group<=0; output_group<=0;
                    replaying<=0;
                    if (cmd_tokens==0 || cmd_tokens>4096) begin done<=1; errors<=1; end
                    else begin tokens<=cmd_tokens; busy<=1; state<=PROBABILITY; end
                end
                PROBABILITY: if (p_valid) begin
                    probability<=p_data;
                    if (save_token) saved_probability<=p_data;
                    if (p_last!=(token==tokens-1)) errors[1]<=1;
                    if (p_data[14:7]==255) errors[2]<=1;
                    state<=LOAD_V;
                end
                LOAD_V: if (v_valid) begin
                    word<=v_data; word_group<=0;
                    if (v_last!=(token==tokens-1 && beat==15)) errors[1]<=1;
                    if (save_token) begin
                        if (beat==15) begin token<=token+1; beat<=0; state<=PROBABILITY; end
                        else beat<=beat+1;
                    end else state<=ISSUE;
                end
                REPLAY_LOAD: begin word<=saved_words[beat]; word_group<=0; state<=ISSUE; end
                ISSUE: begin
                    word_group<=GROUPS_PER_WORD==2 ? !word_group : 1'b0;
                    if (GROUPS_PER_WORD==1 || word_group) begin
                        if (beat==15) state<=DRAIN;
                        else begin beat<=beat+1; state<=replaying ? REPLAY_LOAD : LOAD_V; end
                    end
                end
                DRAIN: if (valid==0) begin
                    if (!replaying && token[0]) begin
                        replaying<=1; probability<=saved_probability; beat<=0; state<=REPLAY_LOAD;
                    end else if (token==tokens-1 || token[8:0]==511) begin
                        output_group<=0; state<=MERGE_READ;
                    end else begin token<=token+1; beat<=0; replaying<=0; state<=PROBABILITY; end
                end
                MERGE_READ: state<=MERGE_ISSUE;
                MERGE_ISSUE: state<=MERGE_ADD;
                MERGE_ADD: state<=MERGE_ALIGN;
                MERGE_ALIGN: state<=MERGE_FINISH_ADD;
                MERGE_FINISH_ADD: state<=MERGE_NORMALIZE;
                MERGE_NORMALIZE: state<=MERGE_SHIFT;
                MERGE_SHIFT: state<=MERGE_WRITE;
                MERGE_WRITE: begin
                    if (output_group==BANK_DEPTH-1) begin
                        output_group<=0;
                        if (token==tokens-1) state<=READ_OUT;
                        else begin token<=token+1; beat<=0; replaying<=0; state<=PROBABILITY; end
                    end else begin output_group<=output_group+1; state<=MERGE_READ; end
                end
                READ_OUT: state<=REGISTER_TOTAL;
                REGISTER_TOTAL: state<=CONVERT;
                CONVERT: state<=PACK;
                PACK: begin
                    for (integer b=0;b<DIMENSIONS_PER_ISSUE;b++)
                        out_data[((GROUPS_PER_WORD==2 ? output_group[0] : 1'b0)*DIMENSIONS_PER_ISSUE+b)*16+:16]<=rounded_output[b];
                    if (GROUPS_PER_WORD==1 || output_group[0]) state<=EMIT;
                    else begin output_group<=output_group+1; state<=READ_OUT; end
                end
                EMIT: if (out_ready) begin
                    if (output_group==BANK_DEPTH-1) begin busy<=0; done<=1; state<=IDLE; end
                    else begin output_group<=output_group+1; state<=READ_OUT; end
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
