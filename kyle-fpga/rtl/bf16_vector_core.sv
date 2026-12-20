`timescale 1ns / 1ps
// BF16 vector operations shared by the normalization, residual, gating and
// activation sites of a BitNet layer. Every command caches its first operand
// vector, optionally reducing a sum of squares, then replays the cache against
// a second operand stream. Caching means the two operand streams never contend
// for one AXI read port, and RMSNorm's second pass reuses the fetched vector.
//
// op 0 copy     y = a
// op 1 add      y = BF16(FP32(a) + FP32(b))
// op 2 multiply y = BF16(FP32(a) * FP32(b))
// op 3 relu2    y = BF16(relu(a) * relu(a))
// op 4 rmsnorm  y = BF16(BF16(FP32(a) * inverse) * FP32(b))
//
// The reduction follows the pinned CPU's eight-lane FP32 cascade, and the
// inverse is a correctly rounded square root followed by a correctly rounded
// reciprocal, matching tools.numerical.rms_norm.
module bf16_vector_core #(
    parameter integer MAX_LEN=6912
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [2:0] cmd_op,
    input logic [15:0] cmd_length,
    input logic [31:0] cmd_epsilon,
    input logic ack,
    output logic busy, done,
    output logic [3:0] errors, // command, first last marker, second last marker, nonfinite
    output logic [31:0] out_inverse,
    input logic [127:0] a_data,
    input logic a_valid, a_last,
    output logic a_ready,
    input logic [127:0] b_data,
    input logic b_valid, b_last,
    output logic b_ready,
    output logic [127:0] out_data,
    output logic out_valid, out_last,
    input logic out_ready
);
    import bitnet_float_pkg::fp32_to_bf16;
    import bitnet_float_pkg::int32_to_fp32;
    import bitnet_fp32_pkg::*;
    localparam logic [2:0] OP_COPY=3'd0, OP_ADD=3'd1, OP_MUL=3'd2, OP_RELU2=3'd3, OP_RMSNORM=3'd4;
    localparam integer BEATS=(MAX_LEN+7)/8;
    localparam integer BEAT_ADDR_W=$clog2(BEATS);

    typedef enum logic [3:0] {IDLE,LOAD,SETTLE,MEAN,EPS_ORDER,EPS_ALIGN,EPS_ROUND,ROOT,INVERSE,
                              PRIME,PREFILL,RUN,FLUSH,EPS_PREPARE,EPS_ADD,EPS_SHIFT} state_t;
    state_t state;
    logic [2:0] operation;
    logic [15:0] length;
    logic [31:0] epsilon;
    wire normalizing=operation==OP_RMSNORM;
    wire binary=operation==OP_ADD || operation==OP_MUL || operation==OP_RMSNORM;

    (* ram_style="block" *) logic [127:0] cache [0:BEATS-1];
    logic [127:0] read_q, word_q;
    logic [15:0] load_beat, issued;
    wire load_fire=a_valid && a_ready;
    wire load_end=load_beat==(length>>3)-1;

    // Elastic square pipeline holds both stages while the cascade flushes.
    logic [127:0] square_word;
    logic [3:0] square_lane;
    fp32_partial_t square_partial;
    fp32_round_leading_t square_leading;
    fp32_round_input_t square_prepared;
    logic square_leading_valid,square_prepared_valid,square_shifted_valid;
    fp32_shift_round_t square_shifted;
    logic square_partial_valid, square_valid, sum_ready, sum_done;
    logic [31:0] square_q, total;
    wire [15:0] square_element=square_word[square_lane[2:0]*16 +:16];
    wire square_advance=!square_valid || sum_ready;
    wire reduce_idle=sum_done;
    wire sum_start=cmd_valid && cmd_ready && cmd_op==OP_RMSNORM &&
                   cmd_length!=0 && cmd_length<=MAX_LEN && cmd_length[2:0]==0;
    fp32_cascade_sum reducer (
        .clk(clk),.resetn(resetn),.start(sum_start),.length(cmd_length),
        .busy(),.done(sum_done),.in_valid(square_valid),.in_ready(sum_ready),
        .in_value(square_q),.total(total)
    );

    logic divide_valid, divide_ready, divide_done, request_sent;
    logic [31:0] divide_result, mean, root_input, root_q;
    fp32_partial_t epsilon_partial;
    fp32_round_input_t epsilon_prepared;
    fp32_add_ordered_t epsilon_ordered;
    fp32_add_input_t epsilon_aligned;
    fp32_shift_round_t epsilon_shifted;
    wire [31:0] divide_a=state==INVERSE ? 32'h3f800000 : total;
    wire [31:0] divide_b=state==INVERSE ? root_q : int32_to_fp32(32'(length));
    fp32_divide divider (
        .clk(clk),.resetn(resetn),.in_valid(divide_valid),.in_ready(divide_ready),
        .in_a(divide_a),.in_b(divide_b),.out_valid(divide_done),.out_value(divide_result)
    );
    logic root_valid, root_ready, root_done;
    logic [31:0] root_result;
    fp32_sqrt rooter (
        .clk(clk),.resetn(resetn),.in_valid(root_valid),.in_ready(root_ready),
        .in_value(root_input),.out_valid(root_done),.out_result(root_result)
    );

    // Element pipeline: operand select, first operation, BF16 round, optional
    // normalization weight product, BF16 round. One common enable holds the
    // stages in lockstep, which costs nothing because a beat leaves only once
    // every eight elements.
    logic [127:0] second_word;
    logic second_valid;
    // Register add alignment, significand addition, normalization, shift and
    // packing separately. Every stage shares the output backpressure enable.
    logic [12:0] pipe_valid, pipe_last;
    fp32_partial_t first_partial_q, second_partial_q, first_product_q, first_product_delayed_q;
    fp32_add_ordered_t first_ordered;
    fp32_add_input_t first_aligned;
    fp32_round_leading_t first_leading;
    fp32_shift_round_t first_shifted,second_shifted;
    fp32_round_input_t first_prepared,second_prepared;
    logic [31:0] operand_a_q,operand_b_q,first_fp32,second_fp32;
    logic [15:0] weight_pipe[0:8],carry_pipe[0:7];
    logic [15:0] first_bf16,result_pipe[8:12];
    logic [2:0] pack_count;

    wire [15:0] element=word_q[issued[2:0]*16 +:16];
    wire [15:0] partner=second_word[issued[2:0]*16 +:16];
    wire [15:0] clamped=bf16_relu(element);
    wire issue_last=issued==length-1;
    wire beat_start=issued[2:0]==0;
    wire can_issue=state==RUN && (!binary || second_valid);
    wire pack_ready=!out_valid || out_ready;
    wire advance=pack_ready && (can_issue || state==FLUSH);
    wire issue_fire=advance && can_issue;
    wire prefetch=issue_fire && issued[2:0]==6 && (issued>>3)+1<(length>>3);
    wire [BEAT_ADDR_W-1:0] read_address=state==PRIME ? BEAT_ADDR_W'(0)
                                                     : BEAT_ADDR_W'((issued>>3)+1);

    // One multiplier and one aligner serve every operation.
    wire [31:0] operand_a=operation==OP_RELU2 ? bf16_to_fp32(clamped) : bf16_to_fp32(element);
    wire [31:0] operand_b=operation==OP_RELU2 ? bf16_to_fp32(clamped)
                          : operation==OP_RMSNORM ? out_inverse : bf16_to_fp32(partner);
    wire [15:0] final_result=normalizing ? fp32_to_bf16(second_fp32) : result_pipe[12];

    assign cmd_ready=resetn && !busy;
    assign a_ready=resetn && state==LOAD && (!normalizing || square_lane==8);
    assign b_ready=resetn && binary && !second_valid && beat_start &&
                   (state==PRIME || state==PREFILL || state==RUN);

    always_ff @(posedge clk) begin
        if (load_fire) cache[load_beat]<=a_data;
        // A single synchronous read port with an address multiplexer. Splitting
        // the constant and variable reads apart defeats block RAM inference.
        if (state==PRIME || prefetch) read_q<=cache[read_address];
        if (state==PREFILL || (issue_fire && issued[2:0]==7 && !issue_last)) word_q<=read_q;
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; operation<=0; length<=0; epsilon<=0;
            load_beat<=0; issued<=0; out_inverse<=32'h3f800000;
            square_word<=0; square_lane<=8; square_partial_valid<=0; square_leading_valid<=0;
            square_prepared_valid<=0; square_shifted_valid<=0;
            square_valid<=0; square_q<=0;
            square_partial<=fp32_special(32'd0);
            divide_valid<=0; root_valid<=0; request_sent<=0;
            mean<=0; root_input<=0; root_q<=0; epsilon_partial<=fp32_special(32'd0);
            second_word<=0; second_valid<=0; pipe_valid<=0; pipe_last<=0;
            first_partial_q<=fp32_special(32'd0); second_partial_q<=fp32_special(32'd0);
            operand_a_q<=0; operand_b_q<=0; first_fp32<=0; second_fp32<=0; first_bf16<=0;
            for (integer i=0;i<9;i++) weight_pipe[i]<=0;
            for (integer i=0;i<8;i++) carry_pipe[i]<=0;
            for (integer i=8;i<13;i++) result_pipe[i]<=0;
            pack_count<=0;
            out_data<=0; out_valid<=0; out_last<=0;
        end else begin
            if (ack) done<=0;
            if (cmd_valid && cmd_ready) begin
                operation<=cmd_op; length<=cmd_length; epsilon<=cmd_epsilon;
                load_beat<=0; issued<=0; errors<=0; done<=0;
                square_lane<=8; square_valid<=0; square_partial_valid<=0; square_leading_valid<=0;
                square_prepared_valid<=0; square_shifted_valid<=0;
                out_inverse<=32'h3f800000;
                second_valid<=0; pipe_valid<=0; pack_count<=0; out_valid<=0; request_sent<=0;
                if (cmd_length==0 || cmd_length>MAX_LEN || cmd_length[2:0]!=0 ||
                    cmd_op>OP_RMSNORM) begin
                    done<=1; errors<=1;
                end else begin busy<=1; state<=LOAD; end
            end
            if (out_valid && out_ready) out_valid<=0;
            if (b_valid && b_ready) begin
                second_word<=b_data; second_valid<=1;
                if (b_last!=(issued[15:3]==(length>>3)-1)) errors[2]<=1;
            end
            if (busy) begin
                if (load_fire) begin
                    load_beat<=load_beat+1;
                    if (a_last!=load_end) errors[1]<=1;
                    if (normalizing) begin square_word<=a_data; square_lane<=0; end
                    if (load_end) state<=normalizing ? SETTLE : PRIME;
                end
                if (square_advance) begin
                    square_valid<=square_shifted_valid;
                    square_shifted_valid<=square_prepared_valid;
                    square_prepared_valid<=square_leading_valid;
                    square_leading_valid<=square_partial_valid;
                    if (square_partial_valid) square_leading<=fp32_classify_round(square_partial);
                    if (square_leading_valid) square_prepared<=fp32_finish_prepare_round(square_leading);
                    if (square_prepared_valid) square_shifted<=fp32_shift_round(square_prepared);
                    if (square_shifted_valid) square_q<=fp32_pack_round(square_shifted);
                    if (square_lane!=8) begin
                        square_partial<=bf16_mul_partial(square_element,square_element);
                        square_partial_valid<=1;
                        square_lane<=square_lane+1;
                    end else square_partial_valid<=0;
                end
                // Reduction sequence: total/length, plus epsilon, square root,
                // then the reciprocal.
                case (state)
                    SETTLE: if (reduce_idle) state<=MEAN;
                    MEAN: if (!request_sent && divide_ready) begin
                        divide_valid<=1; request_sent<=1;
                    end else begin
                        divide_valid<=0;
                        if (divide_done) begin mean<=divide_result; request_sent<=0; state<=EPS_ORDER; end
                    end
                    EPS_ORDER: begin
                        epsilon_ordered<=fp32_order_add(mean,epsilon);
                        state<=EPS_ALIGN;
                    end
                    EPS_ALIGN: begin
                        epsilon_aligned<=fp32_align_add(epsilon_ordered);
                        state<=EPS_ADD;
                    end
                    EPS_ADD: begin epsilon_partial<=fp32_finish_add(epsilon_aligned); state<=EPS_PREPARE; end
                    EPS_PREPARE: begin epsilon_prepared<=fp32_prepare_round(epsilon_partial); state<=EPS_SHIFT; end
                    EPS_SHIFT: begin epsilon_shifted<=fp32_shift_round(epsilon_prepared); state<=EPS_ROUND; end
                    EPS_ROUND: begin
                        root_input<=fp32_pack_round(epsilon_shifted);
                        state<=ROOT;
                    end
                    ROOT: if (!request_sent && root_ready) begin
                        root_valid<=1; request_sent<=1;
                    end else begin
                        root_valid<=0;
                        if (root_done) begin root_q<=root_result; request_sent<=0; state<=INVERSE; end
                    end
                    INVERSE: if (!request_sent && divide_ready) begin
                        divide_valid<=1; request_sent<=1;
                    end else begin
                        divide_valid<=0;
                        if (divide_done) begin
                            out_inverse<=divide_result; request_sent<=0; state<=PRIME;
                        end
                    end
                    PRIME: state<=PREFILL;
                    PREFILL: state<=RUN;
                    RUN: if (issue_fire && issue_last) state<=FLUSH;
                    FLUSH: if (pipe_valid==0 && !out_valid) begin
                        busy<=0; done<=1; state<=IDLE;
                    end
                    default: ;
                endcase
                if (advance) begin
                    pipe_valid<={pipe_valid[11:0],issue_fire};
                    pipe_last<={pipe_last[11:0],issue_fire && issue_last};
                    if (issue_fire) begin
                        issued<=issued+1;
                        if (issued[2:0]==7) second_valid<=0;
                        operand_a_q<=operand_a; operand_b_q<=operand_b;
                        weight_pipe[0]<=partner; carry_pipe[0]<=element;
                    end
                    if (pipe_valid[0]) begin
                        first_ordered<=fp32_order_add(operand_a_q,operand_b_q);
                        first_product_q<=fp32_mul_partial(operand_a_q,operand_b_q);
                    end
                    if (pipe_valid[1]) begin
                        first_aligned<=fp32_align_add(first_ordered);
                        first_product_delayed_q<=first_product_q;
                    end
                    if (pipe_valid[2]) first_partial_q<=operation==OP_ADD
                        ? fp32_finish_add(first_aligned) : first_product_delayed_q;
                    for (integer i=1;i<9;i++) weight_pipe[i]<=weight_pipe[i-1];
                    for (integer i=1;i<8;i++) carry_pipe[i]<=carry_pipe[i-1];
                    first_leading<=fp32_classify_round(first_partial_q);
                    first_prepared<=fp32_finish_prepare_round(first_leading);
                    first_shifted<=fp32_shift_round(first_prepared);
                    first_fp32<=fp32_pack_round(first_shifted);
                    first_bf16<=fp32_to_bf16(first_fp32);
                    result_pipe[8]<=operation==OP_COPY ? carry_pipe[7] : fp32_to_bf16(first_fp32);
                    for (integer i=9;i<13;i++) result_pipe[i]<=result_pipe[i-1];
                    second_partial_q<=bf16_mul_partial(first_bf16,weight_pipe[8]);
                    second_prepared<=fp32_prepare_round(second_partial_q);
                    second_shifted<=fp32_shift_round(second_prepared);
                    second_fp32<=fp32_pack_round(second_shifted);
                    if (pipe_valid[12]) begin
                        if (final_result[14:7]==255) errors[3]<=1;
                        if (pack_count==0) out_data<={112'd0,final_result};
                        else out_data[pack_count*16 +:16]<=final_result;
                        if (pack_count==7 || pipe_last[12]) begin
                            out_valid<=1; out_last<=pipe_last[12]; pack_count<=0;
                        end else pack_count<=pack_count+1;
                    end
                end
            end
        end
    end
endmodule
