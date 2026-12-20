`timescale 1ns / 1ps
// bf16_vector_core with LANES elements per cycle (LANES = 1, 2, 4 or 8), same
// operations, ports and bit-exact results. The 128-bit beat already carries
// eight BF16 elements, so the narrow core's one element per cycle, not the bus,
// set the rate.
//
// - Replay: LANES copies of the narrow core's 13-stage element datapath share
//   one issue/valid pipeline. The cache is read one beat ahead; the second
//   operand stream has a two-beat buffer so a beat can arrive every cycle.
// - RMSNorm load: squares run min(LANES,4) per cycle into
//   fp32_cascade_sum_wide, the pinned CPU order's limit (see that module).
// - Reduction tail (mean, epsilon, root, reciprocal) is the narrow core's.
module bf16_vector_core_wide #(
    parameter integer MAX_LEN=6912,
    parameter integer LANES=8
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
    initial if (LANES!=1 && LANES!=2 && LANES!=4 && LANES!=8) $fatal(1,"bf16_vector_core_wide: LANES must divide 8");
    localparam logic [2:0] OP_COPY=3'd0, OP_ADD=3'd1, OP_MUL=3'd2, OP_RELU2=3'd3, OP_RMSNORM=3'd4;
    localparam integer BEATS=(MAX_LEN+7)/8;
    localparam integer BEAT_ADDR_W=$clog2(BEATS+2);
    localparam integer SQ=LANES>4 ? 4 : LANES;   // squares per cycle
    localparam integer GROUPS=8/LANES;           // issue groups per beat
    localparam integer SQ_GROUPS=8/SQ;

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

    // Square pipeline, SQ lanes in lockstep, elastic against the reducer.
    logic [127:0] square_word;
    logic [3:0] square_group;   // SQ_GROUPS = idle
    logic square_partial_valid,square_leading_valid,square_prepared_valid,square_shifted_valid,square_valid;
    fp32_partial_t square_partial [SQ];
    fp32_round_leading_t square_leading [SQ];
    fp32_round_input_t square_prepared [SQ];
    fp32_shift_round_t square_shifted [SQ];
    logic [SQ-1:0][31:0] square_q;
    logic sum_ready, sum_done;
    logic [31:0] total;
    wire square_advance=!square_valid || sum_ready;
    wire reduce_idle=sum_done;
    wire sum_start=cmd_valid && cmd_ready && cmd_op==OP_RMSNORM &&
                   cmd_length!=0 && cmd_length<=MAX_LEN && cmd_length[2:0]==0;
    // Start the reducer a cycle late from registers: the command checks behind
    // sum_start fanned out to every low/high clear and missed 245 MHz post-route.
    // Its in_ready stays low until it starts, so the square pipeline just waits,
    // and SETTLE reads sum_done only after the whole row has loaded.
    logic sum_start_q;
    logic [15:0] sum_length_q;
    always_ff @(posedge clk) begin
        sum_start_q<=resetn && sum_start;
        sum_length_q<=cmd_length;
    end
    fp32_cascade_sum_wide #(.W(SQ)) reducer (
        .clk(clk),.resetn(resetn),.start(sum_start_q),.length(sum_length_q),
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

    // Second operand: two-beat buffer, popped when a beat's last group issues.
    logic [127:0] second_word [0:1];
    logic [1:0] second_count;
    logic second_head;
    logic [15:0] second_received;
    wire second_valid=second_count!=0;
    wire [127:0] partner_word=second_word[second_head];

    logic [12:0] pipe_valid, pipe_last;
    logic [3:0] pack_group;
    wire [2:0] offset=issued[2:0];
    wire group_last=offset==3'(8-LANES);
    wire issue_last=issued==length-LANES;
    wire can_issue=state==RUN && (!binary || second_valid);
    wire pack_ready=!out_valid || out_ready;
    wire advance=pack_ready && (can_issue || state==FLUSH);
    wire issue_fire=advance && can_issue;
    wire pop_second=issue_fire && group_last && binary;
    wire next_word=issue_fire && group_last && !issue_last;
    wire [BEAT_ADDR_W-1:0] read_address=state==PRIME ? BEAT_ADDR_W'(0) : state==PREFILL ? BEAT_ADDR_W'(1)
                                                     : BEAT_ADDR_W'((issued>>3)+2);
    wire push_second=b_valid && b_ready;

    assign cmd_ready=resetn && !busy;
    assign a_ready=resetn && state==LOAD && (!normalizing || square_group==SQ_GROUPS);
    assign b_ready=resetn && binary && (second_count<2) &&
                   (state==PRIME || state==PREFILL || state==RUN);

    always_ff @(posedge clk) begin
        if (load_fire) cache[load_beat]<=a_data;
        if (state==PRIME || state==PREFILL || next_word) read_q<=cache[read_address];
        if (state==PREFILL || next_word) word_q<=read_q;
    end

    // Element lanes.
    logic [LANES-1:0][15:0] lane_result;
    for (genvar j=0;j<LANES;j++) begin : lane
        wire [15:0] element=word_q[(offset+j)*16 +:16];
        wire [15:0] partner=partner_word[(offset+j)*16 +:16];
        wire [15:0] clamped=bf16_relu(element);
        wire [31:0] operand_a=operation==OP_RELU2 ? bf16_to_fp32(clamped) : bf16_to_fp32(element);
        wire [31:0] operand_b=operation==OP_RELU2 ? bf16_to_fp32(clamped)
                              : operation==OP_RMSNORM ? out_inverse : bf16_to_fp32(partner);
        fp32_partial_t first_partial_q, second_partial_q, first_product_q, first_product_delayed_q;
        fp32_add_ordered_t first_ordered;
        fp32_add_input_t first_aligned;
        fp32_round_leading_t first_leading;
        fp32_shift_round_t first_shifted,second_shifted;
        fp32_round_input_t first_prepared,second_prepared;
        logic [31:0] operand_a_q,operand_b_q,first_fp32,second_fp32;
        logic [15:0] weight_pipe[0:8],carry_pipe[0:7];
        logic [15:0] first_bf16,result_pipe[8:12];
        assign lane_result[j]=normalizing ? fp32_to_bf16(second_fp32) : result_pipe[12];
        always_ff @(posedge clk) begin
            if (!resetn) begin
                first_partial_q<=fp32_special(32'd0); second_partial_q<=fp32_special(32'd0);
                operand_a_q<=0; operand_b_q<=0; first_fp32<=0; second_fp32<=0; first_bf16<=0;
                for (integer i=0;i<9;i++) weight_pipe[i]<=0;
                for (integer i=0;i<8;i++) carry_pipe[i]<=0;
                for (integer i=8;i<13;i++) result_pipe[i]<=0;
            end else if (busy && advance) begin
                if (issue_fire) begin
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
            end
        end
    end

    // Square lanes.
    for (genvar j=0;j<SQ;j++) begin : square
        wire [15:0] square_element=square_word[(square_group*SQ+j)*16 +:16];
        always_ff @(posedge clk) begin
            if (!resetn) begin
                square_partial[j]<=fp32_special(32'd0); square_q[j]<=0;
            end else if (busy && square_advance) begin
                if (square_partial_valid) square_leading[j]<=fp32_classify_round(square_partial[j]);
                if (square_leading_valid) square_prepared[j]<=fp32_finish_prepare_round(square_leading[j]);
                if (square_prepared_valid) square_shifted[j]<=fp32_shift_round(square_prepared[j]);
                if (square_shifted_valid) square_q[j]<=fp32_pack_round(square_shifted[j]);
                if (square_group!=SQ_GROUPS) square_partial[j]<=bf16_mul_partial(square_element,square_element);
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; operation<=0; length<=0; epsilon<=0;
            load_beat<=0; issued<=0; out_inverse<=32'h3f800000;
            square_word<=0; square_group<=SQ_GROUPS; square_partial_valid<=0; square_leading_valid<=0;
            square_prepared_valid<=0; square_shifted_valid<=0; square_valid<=0;
            divide_valid<=0; root_valid<=0; request_sent<=0;
            mean<=0; root_input<=0; root_q<=0; epsilon_partial<=fp32_special(32'd0);
            second_count<=0; second_head<=0; second_received<=0;
            pipe_valid<=0; pipe_last<=0; pack_group<=0;
            out_data<=0; out_valid<=0; out_last<=0;
        end else begin
            if (ack) done<=0;
            if (cmd_valid && cmd_ready) begin
                operation<=cmd_op; length<=cmd_length; epsilon<=cmd_epsilon;
                load_beat<=0; issued<=0; errors<=0; done<=0;
                square_group<=SQ_GROUPS; square_valid<=0; square_partial_valid<=0; square_leading_valid<=0;
                square_prepared_valid<=0; square_shifted_valid<=0;
                out_inverse<=32'h3f800000;
                second_count<=0; second_head<=0; second_received<=0;
                pipe_valid<=0; pack_group<=0; out_valid<=0; request_sent<=0;
                if (cmd_length==0 || cmd_length>MAX_LEN || cmd_length[2:0]!=0 ||
                    cmd_op>OP_RMSNORM) begin
                    done<=1; errors<=1;
                end else begin busy<=1; state<=LOAD; end
            end
            if (out_valid && out_ready) out_valid<=0;
            if (push_second) begin
                second_word[second_head^second_count[0]]<=b_data;
                second_received<=second_received+1;
                if (b_last!=(second_received==(length>>3)-1)) errors[2]<=1;
            end
            if (push_second || pop_second) begin
                second_count<=second_count+push_second-pop_second;
                if (pop_second) second_head<=!second_head;
            end
            if (busy) begin
                if (load_fire) begin
                    load_beat<=load_beat+1;
                    if (a_last!=load_end) errors[1]<=1;
                    if (normalizing) begin square_word<=a_data; square_group<=0; end
                    if (load_end) state<=normalizing ? SETTLE : PRIME;
                end
                if (square_advance) begin
                    square_valid<=square_shifted_valid;
                    square_shifted_valid<=square_prepared_valid;
                    square_prepared_valid<=square_leading_valid;
                    square_leading_valid<=square_partial_valid;
                    if (square_group!=SQ_GROUPS) begin
                        square_partial_valid<=1; square_group<=square_group+1;
                    end else square_partial_valid<=0;
                end
                case (state)
                    SETTLE: if (reduce_idle) state<=MEAN;
                    MEAN: if (!request_sent && divide_ready) begin
                        divide_valid<=1; request_sent<=1;
                    end else begin
                        divide_valid<=0;
                        if (divide_done) begin mean<=divide_result; request_sent<=0; state<=EPS_ORDER; end
                    end
                    EPS_ORDER: begin epsilon_ordered<=fp32_order_add(mean,epsilon); state<=EPS_ALIGN; end
                    EPS_ALIGN: begin epsilon_aligned<=fp32_align_add(epsilon_ordered); state<=EPS_ADD; end
                    EPS_ADD: begin epsilon_partial<=fp32_finish_add(epsilon_aligned); state<=EPS_PREPARE; end
                    EPS_PREPARE: begin epsilon_prepared<=fp32_prepare_round(epsilon_partial); state<=EPS_SHIFT; end
                    EPS_SHIFT: begin epsilon_shifted<=fp32_shift_round(epsilon_prepared); state<=EPS_ROUND; end
                    EPS_ROUND: begin root_input<=fp32_pack_round(epsilon_shifted); state<=ROOT; end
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
                        if (divide_done) begin out_inverse<=divide_result; request_sent<=0; state<=PRIME; end
                    end
                    PRIME: state<=PREFILL;
                    PREFILL: state<=RUN;
                    RUN: if (issue_fire && issue_last) state<=FLUSH;
                    FLUSH: if (pipe_valid==0 && !out_valid) begin busy<=0; done<=1; state<=IDLE; end
                    default: ;
                endcase
                if (advance) begin
                    pipe_valid<={pipe_valid[11:0],issue_fire};
                    pipe_last<={pipe_last[11:0],issue_fire && issue_last};
                    if (issue_fire) issued<=issued+LANES;
                    if (pipe_valid[12]) begin
                        for (integer j=0;j<LANES;j++) if (lane_result[j][14:7]==255) errors[3]<=1;
                        if (pack_group==0) out_data<={{(128-16*LANES){1'b0}},lane_result};
                        else out_data[pack_group*16*LANES +:16*LANES]<=lane_result;
                        if (pack_group==GROUPS-1 || pipe_last[12]) begin
                            out_valid<=1; out_last<=pipe_last[12]; pack_group<=0;
                        end else pack_group<=pack_group+1;
                    end
                end
            end
        end
    end
endmodule
