`timescale 1ns / 1ps
// fp32_cascade_sum with W squares accepted per cycle (W = 1, 2 or 4), bit-exact
// with it: every accumulator sees the same additions in the same order.
//
// The pinned CPU order is 32 interleaved accumulators (eight lanes, four
// streams) over 512-element chunks, a flush of each chunk into a second bank,
// a merge of the banks, a combine of the four streams and a serial sum of the
// eight lanes. Each accumulator is revisited every 32/W cycles and an add takes
// seven, so W is at most 4. The flush, merge and combine adds are independent
// across accumulators, so here they issue W per cycle through the same
// pipelined adders instead of one every seven cycles. The short tail (length
// not a multiple of 32) and the final eight-term sum stay serial.
module fp32_cascade_sum_wide #(parameter integer W=4) (
    input logic clk, resetn,
    input logic start,
    input logic [15:0] length,
    output logic busy, done,
    input logic in_valid,
    output logic in_ready,
    input logic [W-1:0][31:0] in_value,
    output logic [31:0] total
);
    import bitnet_fp32_pkg::*;
    initial if (W!=1 && W!=2 && W!=4) $fatal(1,"fp32_cascade_sum_wide: W must be 1, 2 or 4");
    typedef enum logic [3:0] {IDLE, BODY, FLUSH, MERGE, TAIL_TAKE, TAIL_ADD, COMBINE, SUM, FINISH} state_t;
    state_t state;
    logic [31:0] low [0:31], high [0:31];
    logic [15:0] count, issued, size, body;
    logic [5:0] cursor;          // FLUSH/MERGE/COMBINE: next accumulator to issue
    logic [1:0] stream;          // COMBINE: stream 1..3
    logic [3:0] sum_index;       // SUM: lane 0..7
    logic [2:0] tail_index;      // TAIL: element of the held group
    logic [W-1:0][31:0] tail_value;
    logic [7:0] inflight;
    logic serial_sent;

    // Destination tag: kind 0 low[i], 1 high[i] (and clear low[i]), 2 total.
    typedef struct packed {logic [1:0] kind; logic [4:0] index;} dest_t;
    logic [W-1:0] issue_valid;
    logic [W-1:0][31:0] issue_a, issue_b;
    dest_t [W-1:0] issue_dest;

    // W independent add pipelines: operands, order, align, finish, prepare, shift, write.
    logic [W-1:0] v0, v1, v2, v3, v4, v5;
    logic [W-1:0][31:0] a0, b0;
    dest_t [W-1:0] d0, d1, d2, d3, d4, d5;
    fp32_add_ordered_t ordered [W];
    fp32_add_input_t aligned [W];
    fp32_partial_t partial [W];
    fp32_round_input_t prepared [W];
    fp32_shift_round_t shifted [W];

    wire body_take=state==BODY && issued<body && (issued[8:0]!=0 || issued==count);
    assign in_ready=resetn && (body_take || state==TAIL_TAKE);
    wire [4:0] tail_destination={2'b0,count[2:0]};
    wire [3:0] writes=$countones(v5);
    wire [3:0] issues=$countones(issue_valid);
    wire drained=inflight==0 && issue_valid==0;

    always_comb begin
        issue_valid='0; issue_a='0; issue_b='0; issue_dest='0;
        for (integer j=0;j<W;j++) begin
            case (state)
                BODY: if (in_valid && body_take) begin
                    issue_valid[j]=1; issue_a[j]=low[5'(issued+j)]; issue_b[j]=in_value[j];
                    issue_dest[j]='{2'd0,5'(issued+j)};
                end
                FLUSH: if (cursor<32) begin
                    issue_valid[j]=1; issue_a[j]=high[5'(cursor+j)]; issue_b[j]=low[5'(cursor+j)];
                    issue_dest[j]='{2'd1,5'(cursor+j)};
                end
                MERGE: if (cursor<32) begin
                    issue_valid[j]=1; issue_a[j]=low[5'(cursor+j)]; issue_b[j]=high[5'(cursor+j)];
                    issue_dest[j]='{2'd0,5'(cursor+j)};
                end
                COMBINE: if (cursor<8 && cursor+j<8) begin
                    issue_valid[j]=1; issue_a[j]=low[5'(cursor+j)]; issue_b[j]=low[{stream,3'(cursor+j)}];
                    issue_dest[j]='{2'd0,5'(cursor+j)};
                end
                default: ;
            endcase
        end
        if (state==TAIL_ADD && !serial_sent) begin
            issue_valid[0]=1; issue_a[0]=low[tail_destination]; issue_b[0]=tail_value[tail_index];
            issue_dest[0]='{2'd0,tail_destination};
        end
        if (state==SUM && !serial_sent && sum_index<8) begin
            issue_valid[0]=1; issue_a[0]=total; issue_b[0]=low[5'(sum_index)];
            issue_dest[0]='{2'd2,5'd0};
        end
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            v0<=0; v1<=0; v2<=0; v3<=0; v4<=0; v5<=0;
        end else begin
            v0<=issue_valid; v1<=v0; v2<=v1; v3<=v2; v4<=v3; v5<=v4;
        end
        for (integer j=0;j<W;j++) begin
            if (issue_valid[j]) begin a0[j]<=issue_a[j]; b0[j]<=issue_b[j]; d0[j]<=issue_dest[j]; end
            if (v0[j]) begin ordered[j]<=fp32_order_add(a0[j],b0[j]); d1[j]<=d0[j]; end
            if (v1[j]) begin aligned[j]<=fp32_align_add(ordered[j]); d2[j]<=d1[j]; end
            if (v2[j]) begin partial[j]<=fp32_finish_add(aligned[j]); d3[j]<=d2[j]; end
            if (v3[j]) begin prepared[j]<=fp32_prepare_round(partial[j]); d4[j]<=d3[j]; end
            if (v4[j]) begin shifted[j]<=fp32_shift_round(prepared[j]); d5[j]<=d4[j]; end
        end
    end

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; total<=0;
            count<=0; issued<=0; size<=0; body<=0; cursor<=0; stream<=1; sum_index<=0;
            tail_index<=0; tail_value<='0; inflight<=0; serial_sent<=0;
            for (integer i=0;i<32;i=i+1) begin low[i]<=0; high[i]<=0; end
        end else if (start && !busy) begin
            size<=length; body<={length[15:5],5'b0}; count<=0; issued<=0;
            cursor<=0; stream<=1; sum_index<=0; total<=0; done<=0; busy<=1; serial_sent<=0;
            for (integer i=0;i<32;i=i+1) begin low[i]<=0; high[i]<=0; end
            state<=length<32 ? MERGE : BODY;
        end else begin
            inflight<=inflight+issues-writes;
            for (integer j=0;j<W;j++) if (v5[j]) begin
                case (d5[j].kind)
                    2'd0: low[d5[j].index]<=fp32_pack_round(shifted[j]);
                    2'd1: begin high[d5[j].index]<=fp32_pack_round(shifted[j]); low[d5[j].index]<=0; end
                    default: total<=fp32_pack_round(shifted[j]);
                endcase
            end
            case (state)
                BODY: begin
                    if (in_valid && body_take) issued<=issued+W;
                    if (v5!=0) begin
                        count<=count+W;
                        if (9'(count+W)==0) begin state<=FLUSH; cursor<=0; end
                        else if (count+W==body) begin state<=MERGE; cursor<=0; end
                    end
                end
                FLUSH: if (cursor<32) cursor<=cursor+W;
                    else if (drained) begin cursor<=0; state<=count==body ? MERGE : BODY; end
                MERGE: if (cursor<32) cursor<=cursor+W;
                    else if (drained) begin cursor<=0; state<=count==size ? COMBINE : TAIL_TAKE; end
                TAIL_TAKE: if (in_valid) begin tail_value<=in_value; tail_index<=0; serial_sent<=0; state<=TAIL_ADD; end
                TAIL_ADD: if (!serial_sent) serial_sent<=1;
                    else if (drained) begin
                        serial_sent<=0; count<=count+1;
                        if (count+1==size) begin cursor<=0; stream<=1; state<=COMBINE; end
                        else if (tail_index==W-1) state<=TAIL_TAKE;
                        else tail_index<=tail_index+1;
                    end
                COMBINE: if (cursor<8) cursor<=cursor+W;
                    else if (drained) begin
                        cursor<=0;
                        if (stream==3) begin stream<=1; sum_index<=0; serial_sent<=0; state<=SUM; end
                        else stream<=stream+1;
                    end
                SUM: if (!serial_sent) serial_sent<=1;
                    else if (drained) begin
                        serial_sent<=0;
                        if (sum_index==7) begin done<=1; busy<=0; state<=IDLE; end
                        else sum_index<=sum_index+1;
                    end
                default: ;
            endcase
        end
    end
endmodule
