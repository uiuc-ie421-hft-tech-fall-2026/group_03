`timescale 1ns / 1ps
// One LM-head lane with the exact two-pass head (U55C, per-channel images).
// Same command interface and result as lm_head_dma: the BF16 argmax of the
// lane's rows, lowest row on an exact tie.
//
// A command whose rows all lie in this lane's channel slice, without logit
// capture, runs in two passes:
//   1. lm_head_int8_pass streams the lane's int8 rows from INT8_TABLE (161
//      beats per row instead of 320) and keeps every row whose upper bound
//      reaches the best lower bound of any lane (global_lb);
//   2. each kept row is rescored exactly by lm_head_dma as a one-row BF16
//      command, and the best is kept (greater logit, or equal and lower row).
// If no row is kept (every row lost to another lane), the lane rescores its
// own best-bound row, so it always returns a real BF16 logit.
// Overflow (a row survives while all CAND slots hold live rows) or invalid
// input (zero/nonfinite hidden, nonfinite bound) reruns the whole command in
// BF16 through lm_head_dma, so the result is exact in every case. Any other
// command (capture, rows outside the slice) goes straight to lm_head_dma.
// Pass 1 cannot see BF16 row faults (out-of-range exponents) in rows it
// prunes; only rescored rows report engine errors.
module lm_head_two_pass_lane #(parameter integer LANE=0, CHANNEL_ROWS=0, CAND=64, HB=24, MACW=16,
                               parameter logic [39:0] CHANNEL_TABLE=0, CHANNEL_STRIDE=0, INT8_TABLE=0) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_hidden_addr, cmd_logits_addr,
    input logic [31:0] cmd_first_row, cmd_rows,
    input logic cmd_capture,
    input logic ack,
    output logic busy, done,
    output logic [3:0] errors,
    output logic [2:0] engine_errors,
    output logic [31:0] selected_token, completed_rows, cycles, read_beats, write_beats,
    output logic [15:0] selected_logit,
    input logic [31:0] global_lb,
    output logic lb_live,
    output logic [31:0] lb_key,
    output logic [31:0] stat_kept, stat_rescored, stat_peak,
    output logic stat_overflow, stat_invalid, stat_two_pass,
    output logic [39:0] m_axi_araddr,
    output logic [7:0] m_axi_arlen,
    output logic [2:0] m_axi_arsize,
    output logic [1:0] m_axi_arburst,
    output logic [5:0] m_axi_arid,
    output logic [3:0] m_axi_arcache,
    output logic [2:0] m_axi_arprot,
    output logic m_axi_arlock,
    output logic [3:0] m_axi_arqos,
    output logic m_axi_arvalid,
    input logic m_axi_arready,
    input logic [127:0] m_axi_rdata,
    input logic [1:0] m_axi_rresp,
    input logic [5:0] m_axi_rid,
    input logic m_axi_rlast, m_axi_rvalid,
    output logic m_axi_rready,
    output logic [39:0] m_axi_awaddr,
    output logic [7:0] m_axi_awlen,
    output logic [2:0] m_axi_awsize,
    output logic [1:0] m_axi_awburst,
    output logic [5:0] m_axi_awid,
    output logic [3:0] m_axi_awcache,
    output logic [2:0] m_axi_awprot,
    output logic m_axi_awlock,
    output logic [3:0] m_axi_awqos,
    output logic m_axi_awvalid,
    input logic m_axi_awready,
    output logic [127:0] m_axi_wdata,
    output logic [15:0] m_axi_wstrb,
    output logic m_axi_wlast, m_axi_wvalid,
    input logic m_axi_wready,
    input logic [1:0] m_axi_bresp,
    input logic [5:0] m_axi_bid,
    input logic m_axi_bvalid,
    output logic m_axi_bready
);
    localparam integer CW=$clog2(CAND);
    localparam logic [31:0] ROW_BYTES=32'd2576;
    typedef enum logic [3:0] {IDLE,FWD_ISSUE,FWD_WAIT,P1_HIDDEN,P1_WAIT,P1_STREAM,
                              P2_SCAN,P2_ISSUE,P2_WAIT,FINISH} state_t;
    state_t state;
    logic [39:0] hidden_addr, logits_addr;
    logic [31:0] first_row, rows;
    logic capture, two_pass_cmd, use_reader, fallback;
    logic [31:0] inner_first_row, inner_rows;
    logic inner_capture;
    logic [CW:0] scan;
    logic rescored_any, last_try;
    logic best_valid;
    logic [31:0] best_row, acc_beats;
    logic [15:0] best_logit;

    // ---- inner BF16 lane ----
    logic inner_ready, inner_busy, inner_done;
    logic [3:0] inner_errors;
    logic [2:0] inner_engine_errors;
    logic [31:0] inner_token, inner_completed, inner_read_beats, inner_write_beats;
    logic [15:0] inner_logit;
    logic [39:0] i_araddr; logic [7:0] i_arlen; logic [2:0] i_arsize; logic [1:0] i_arburst;
    logic [5:0] i_arid; logic [3:0] i_arcache; logic [2:0] i_arprot; logic i_arlock; logic [3:0] i_arqos;
    logic i_arvalid, i_rready;
    wire inner_valid=state==FWD_ISSUE || state==P2_ISSUE;
    lm_head_dma #(.LANE(LANE),.CHANNEL_TABLE(CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(CHANNEL_ROWS)) dma (
        .clk(clk),.resetn(resetn),.cmd_valid(inner_valid),.cmd_ready(inner_ready),
        .cmd_hidden_addr(hidden_addr),.cmd_logits_addr(logits_addr),
        .cmd_first_row(inner_first_row),.cmd_rows(inner_rows),.cmd_capture(inner_capture),
        .ack(1'b0),.busy(inner_busy),.done(inner_done),.errors(inner_errors),.engine_errors(inner_engine_errors),
        .selected_token(inner_token),.completed_rows(inner_completed),.cycles(),
        .read_beats(inner_read_beats),.write_beats(inner_write_beats),.selected_logit(inner_logit),
        .m_axi_araddr(i_araddr),.m_axi_arlen(i_arlen),.m_axi_arsize(i_arsize),.m_axi_arburst(i_arburst),
        .m_axi_arid(i_arid),.m_axi_arcache(i_arcache),.m_axi_arprot(i_arprot),.m_axi_arlock(i_arlock),
        .m_axi_arqos(i_arqos),.m_axi_arvalid(i_arvalid),.m_axi_arready(use_reader ? 1'b0 : m_axi_arready),
        .m_axi_rdata(m_axi_rdata),.m_axi_rresp(m_axi_rresp),.m_axi_rid(m_axi_rid),.m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid(use_reader ? 1'b0 : m_axi_rvalid),.m_axi_rready(i_rready),
        .m_axi_awaddr(m_axi_awaddr),.m_axi_awlen(m_axi_awlen),.m_axi_awsize(m_axi_awsize),
        .m_axi_awburst(m_axi_awburst),.m_axi_awid(m_axi_awid),.m_axi_awcache(m_axi_awcache),
        .m_axi_awprot(m_axi_awprot),.m_axi_awlock(m_axi_awlock),.m_axi_awqos(m_axi_awqos),
        .m_axi_awvalid(m_axi_awvalid),.m_axi_awready(m_axi_awready),.m_axi_wdata(m_axi_wdata),
        .m_axi_wstrb(m_axi_wstrb),.m_axi_wlast(m_axi_wlast),.m_axi_wvalid(m_axi_wvalid),
        .m_axi_wready(m_axi_wready),.m_axi_bresp(m_axi_bresp),.m_axi_bid(m_axi_bid),
        .m_axi_bvalid(m_axi_bvalid),.m_axi_bready(m_axi_bready));

    // ---- pass-1 reader and engine ----
    logic rd_cmd_valid, rd_ready, rd_done, rd_error, rd_valid, rd_last, rd_take;
    logic [39:0] rd_addr;
    logic [31:0] rd_bytes, rd_beats;
    logic [127:0] rd_data;
    logic [39:0] r_araddr; logic [7:0] r_arlen; logic [2:0] r_arsize; logic [1:0] r_arburst;
    logic [5:0] r_arid; logic [3:0] r_arcache; logic [2:0] r_arprot; logic r_arlock; logic [3:0] r_arqos;
    logic r_arvalid, r_rready;
    axi_read_stream reader (
        .clk(clk),.resetn(resetn),.cmd_valid(rd_cmd_valid),.cmd_ready(rd_ready),
        .cmd_addr(rd_addr),.cmd_bytes(rd_bytes),.busy(),.done(rd_done),.error(rd_error),
        .data(rd_data),.data_valid(rd_valid),.data_ready(rd_take),.data_last(rd_last),
        .cycles(),.beats(rd_beats),.address_stalls(),.data_stalls(),.memory_wait(),
        .m_axi_araddr(r_araddr),.m_axi_arlen(r_arlen),.m_axi_arsize(r_arsize),.m_axi_arburst(r_arburst),
        .m_axi_arid(r_arid),.m_axi_arcache(r_arcache),.m_axi_arprot(r_arprot),.m_axi_arlock(r_arlock),
        .m_axi_arqos(r_arqos),.m_axi_arvalid(r_arvalid),.m_axi_arready(use_reader ? m_axi_arready : 1'b0),
        .m_axi_rdata(m_axi_rdata),.m_axi_rresp(m_axi_rresp),.m_axi_rid(m_axi_rid),.m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid(use_reader ? m_axi_rvalid : 1'b0),.m_axi_rready(r_rready));
    assign m_axi_araddr=use_reader ? r_araddr : i_araddr;
    assign m_axi_arlen=use_reader ? r_arlen : i_arlen;
    assign m_axi_arsize=use_reader ? r_arsize : i_arsize;
    assign m_axi_arburst=use_reader ? r_arburst : i_arburst;
    assign m_axi_arid=use_reader ? r_arid : i_arid;
    assign m_axi_arcache=use_reader ? r_arcache : i_arcache;
    assign m_axi_arprot=use_reader ? r_arprot : i_arprot;
    assign m_axi_arlock=use_reader ? r_arlock : i_arlock;
    assign m_axi_arqos=use_reader ? r_arqos : i_arqos;
    assign m_axi_arvalid=use_reader ? r_arvalid : i_arvalid;
    assign m_axi_rready=use_reader ? r_rready : i_rready;

    logic p_start, p_busy, p_done, p_overflow, p_invalid, p_streaming, h_ready, w_ready;
    logic [CW-1:0] cand_index;
    logic cand_valid;
    logic [31:0] cand_row, local_best_row, p_kept, p_peak, local_lb;
    logic in_hidden;
    lm_head_int8_pass #(.CAND(CAND),.HB(HB),.MACW(MACW)) pass (
        .clk(clk),.resetn(resetn),.start(p_start),.rows(rows),.busy(p_busy),.done(p_done),
        .overflow(p_overflow),.invalid(p_invalid),.streaming(p_streaming),
        .hidden_data(rd_data),.hidden_valid(rd_valid && in_hidden),.hidden_ready(h_ready),
        .weight_data(rd_data),.weight_valid(rd_valid && !in_hidden),.weight_ready(w_ready),
        .global_lb(global_lb),.local_lb(local_lb),.lb(),
        .cand_index(cand_index),.cand_valid(cand_valid),.cand_row(cand_row),.cand_ukey(),
        .local_best_row(local_best_row),.kept_rows(p_kept),.peak_candidates(p_peak));
    assign rd_take=in_hidden ? h_ready : w_ready;
    assign cand_index=scan[CW-1:0];
    assign lb_key=local_lb;

    wire [32:0] row_end={1'b0,cmd_first_row}+{1'b0,cmd_rows};
    wire in_slice=CHANNEL_STRIDE!=0 && INT8_TABLE!=0 && cmd_rows!=0 && !cmd_capture &&
                  cmd_hidden_addr[3:0]==0 &&
                  cmd_first_row>=32'(LANE*CHANNEL_ROWS) && row_end<=33'((LANE+1)*CHANNEL_ROWS);
    function automatic logic greater(input logic [15:0] a,b);
        if (a[14:0]==0 && b[14:0]==0) greater=0;
        else if (a[15]!=b[15]) greater=!a[15];
        else greater=a[15] ? a[14:0]<b[14:0] : a[14:0]>b[14:0];
    endfunction
    wire better=!best_valid || greater(inner_logit,best_logit) ||
                (!greater(best_logit,inner_logit) && inner_token<best_row);
    assign cmd_ready=resetn && !busy;
    assign rd_cmd_valid=state==P1_HIDDEN || (state==P1_WAIT && !in_hidden);
    // rd_done is a pulse; rd_fin holds it until the state machine uses it.
    // rd_live / inner_live: the child's beat counter belongs to this command.
    logic rd_fin, rd_live, inner_live;
    wire rd_end=rd_fin || rd_done;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; engine_errors<=0;
            selected_token<=32'hffffffff; selected_logit<=0; completed_rows<=0; cycles<=0;
            read_beats<=0; write_beats<=0; use_reader<=0; p_start<=0; in_hidden<=1;
            lb_live<=0; acc_beats<=0; stat_kept<=0; stat_rescored<=0; stat_peak<=0;
            stat_overflow<=0; stat_invalid<=0; stat_two_pass<=0; rd_fin<=0; rd_live<=0; inner_live<=0;
        end else begin
            p_start<=0;
            if (busy) cycles<=cycles+1;
            read_beats<=acc_beats+(rd_live ? rd_beats : 32'd0)+(inner_live ? inner_read_beats : 32'd0);
            write_beats<=inner_live || state==FINISH || !busy ? inner_write_beats : write_beats;
            if (rd_done) rd_fin<=1;
            if (rd_cmd_valid && rd_ready) begin rd_fin<=0; rd_live<=1; end
            if (inner_valid && inner_ready) inner_live<=1;
            if (cmd_valid && cmd_ready) begin
                done<=0; errors<=0; engine_errors<=0; selected_token<=32'hffffffff; selected_logit<=0;
                completed_rows<=0; cycles<=0; acc_beats<=0; busy<=1; write_beats<=0;
                hidden_addr<=cmd_hidden_addr; logits_addr<=cmd_logits_addr;
                first_row<=cmd_first_row; rows<=cmd_rows; capture<=cmd_capture;
                inner_first_row<=cmd_first_row; inner_rows<=cmd_rows; inner_capture<=cmd_capture;
                best_valid<=0; best_row<=32'hffffffff; best_logit<=0; rescored_any<=0; last_try<=0;
                stat_kept<=0; stat_rescored<=0; stat_peak<=0; stat_overflow<=0; stat_invalid<=0;
                stat_two_pass<=in_slice; fallback<=0;
                if (in_slice) begin
                    state<=P1_HIDDEN; use_reader<=1; in_hidden<=1; p_start<=1; lb_live<=1;
                    rd_addr<=cmd_hidden_addr; rd_bytes<=32'd5120;
                end else state<=FWD_ISSUE;
            end else case (state)
                FWD_ISSUE: if (inner_ready) state<=FWD_WAIT;
                FWD_WAIT: if (inner_done) begin
                    errors<=inner_errors; engine_errors<=inner_engine_errors;
                    selected_token<=inner_token; selected_logit<=inner_logit;
                    completed_rows<=inner_completed;
                    acc_beats<=acc_beats+inner_read_beats; inner_live<=0;
                    state<=FINISH;
                end
                P1_HIDDEN: if (rd_ready) state<=P1_WAIT;
                // in_hidden: wait for the hidden read and the conversion. !in_hidden:
                // the weight read command is being offered (rd_cmd_valid).
                P1_WAIT: if (in_hidden) begin
                        if (rd_end && rd_error) begin
                            errors<=4'd2; acc_beats<=acc_beats+rd_beats; rd_live<=0; state<=FINISH;
                        end else if (rd_end && p_done) begin          // invalid hidden: rerun in BF16
                            acc_beats<=acc_beats+rd_beats; rd_live<=0; use_reader<=0; fallback<=1; stat_invalid<=1; state<=FWD_ISSUE;
                        end else if (rd_end && p_streaming) begin
                            acc_beats<=acc_beats+rd_beats; rd_live<=0; in_hidden<=0;
                            rd_addr<=INT8_TABLE+40'(LANE)*CHANNEL_STRIDE+40'(first_row-32'(LANE*CHANNEL_ROWS))*40'(ROW_BYTES);
                            rd_bytes<=rows*ROW_BYTES;
                        end
                    end else if (rd_ready) state<=P1_STREAM;
                P1_STREAM: if (rd_end && !p_busy) begin
                    acc_beats<=acc_beats+rd_beats; rd_live<=0; use_reader<=0;
                    stat_kept<=p_kept; stat_peak<=p_peak; stat_overflow<=p_overflow; stat_invalid<=p_invalid;
                    if (rd_error) begin errors<=4'd2; state<=FINISH; end
                    else if (p_overflow || p_invalid) begin fallback<=1; state<=FWD_ISSUE; end
                    else begin scan<=0; state<=P2_SCAN; end
                end
                P2_SCAN: begin
                    if (scan==CAND) begin
                        if (!rescored_any && !last_try) begin
                            last_try<=1; inner_first_row<=first_row+local_best_row; inner_rows<=1;
                            inner_capture<=0; state<=P2_ISSUE;
                        end else begin
                            selected_token<=best_row; selected_logit<=best_logit; completed_rows<=rows;
                            state<=FINISH;
                        end
                    end else if (cand_valid) begin
                        inner_first_row<=first_row+cand_row; inner_rows<=1; inner_capture<=0;
                        state<=P2_ISSUE;
                    end else scan<=scan+1'b1;
                end
                P2_ISSUE: if (inner_ready) state<=P2_WAIT;
                P2_WAIT: if (inner_done) begin
                    acc_beats<=acc_beats+inner_read_beats; inner_live<=0;
                    stat_rescored<=stat_rescored+1; rescored_any<=1;
                    engine_errors<=engine_errors|inner_engine_errors;
                    if (inner_errors!=0) begin errors<=inner_errors; state<=FINISH; end
                    else begin
                        if (better) begin best_valid<=1; best_row<=inner_token; best_logit<=inner_logit; end
                        if (!last_try) scan<=scan+1'b1;
                        state<=P2_SCAN;
                    end
                end
                FINISH: begin busy<=0; done<=1; lb_live<=0; use_reader<=0; in_hidden<=1; state<=IDLE; end
                default: if (ack) done<=0;
            endcase
        end
    end
endmodule
