`timescale 1ns / 1ps
// Pass 1 of the exact two-pass LM head, for one lane.
//
// Streams the lane's int8 rows (tools/pack_model.py --int8-head: per row one
// header beat with BF16 scale s and BF16 bound e >= max|w - s*q|, then 160 beats
// of 16 int8 q) against the hidden vector converted once to fixed point, 16
// weights per cycle, and keeps every row that could still be the BF16 argmax.
//
// Hidden: E = max biased exponent, F = 149 - E, H = round(h * 2^F) in 24 bits,
// so |h - H*2^-F| <= delta = 2^-(F+1). Row: D = sum q*H exactly (48 bits),
// Q1 = sum|q|. For the exact logit x = sum w*h,
//   |x - s*D*2^-F| <= s*Q1*delta + e*(sum|H|*2^-F + 2560*delta) = B.
// A = s*D*2^-F and B are formed in FP32; M = B + (|A|+B)*2^-6 covers every FP32
// rounding here (each below 2^-22 of |A|+B) and BF16 rounding of the logit
// (two logits that round to the same BF16 differ by less than 2^-7 of |x|).
// U = A+M >= x and L = A-M <= x, so a row whose U is below the best L of any
// row cannot be the argmax and cannot tie it.
//
// Candidates: CAND slots of (row, U). A row is kept when U >= LB, the larger of
// this lane's best L and global_lb (the best L of every lane, broadcast). A
// background sweep frees slots whose U fell below LB. A row that finds no free
// slot sets overflow, and nonfinite or degenerate input sets invalid; the lane
// then reruns its rows in BF16, so the result stays exact.
// HB: hidden fixed-point width (24, or 16: offline, 16 bits keeps at most one
// more candidate per lane). MACW: int8 products per cycle (16 takes a beat per
// cycle; 8 takes each beat over two cycles with half the multipliers).
module lm_head_int8_pass #(parameter integer CAND=64, parameter integer HB=24, parameter integer MACW=16) (
    input logic clk, resetn,
    input logic start,
    input logic [31:0] rows,
    output logic busy, done, overflow, invalid,
    output logic streaming,                // ready for the weight stream
    input logic [127:0] hidden_data,
    input logic hidden_valid,
    output logic hidden_ready,
    input logic [127:0] weight_data,
    input logic weight_valid,
    output logic weight_ready,
    input logic [31:0] global_lb,          // order key of the best L over all lanes
    output logic [31:0] local_lb,          // order key of this lane's best L
    output logic [31:0] lb,                // max(local_lb, global_lb)
    input logic [$clog2(CAND)-1:0] cand_index,
    output logic cand_valid,
    output logic [31:0] cand_row, cand_ukey,
    output logic [31:0] local_best_row,    // row of local_lb (valid after any row)
    output logic [31:0] kept_rows, peak_candidates
);
    import bitnet_fp32_pkg::*;
    localparam integer CW=$clog2(CAND);
    localparam integer GROUPS=MACW/4;
    initial if (!(HB>=16 && HB<=24) || !(MACW==16 || MACW==8))
        $fatal(1,"lm_head_int8_pass: HB must be 16..24 and MACW 16 or 8");
    localparam logic [31:0] NEG_INF_KEY=32'h007fffff;   // key(0xff800000)
    function automatic logic [31:0] order_key(input logic [31:0] x);
        return x[31] ? ~x : {1'b1,x[30:0]};
    endfunction
    function automatic logic nonfinite(input logic [31:0] x);
        return x[30:23]==8'hff;
    endfunction
    // Truncating signed-integer to FP32 (error below 2^-23 relative, covered by M).
    function automatic logic [31:0] int_to_fp32(input logic signed [47:0] value);
        logic [47:0] magnitude, normal;
        integer lead;
        begin
            magnitude=value[47] ? -value : value;
            lead=-1;
            for (integer i=0;i<48;i++) if (magnitude[i]) lead=i;
            if (lead<0) return 32'd0;
            normal=magnitude<<(47-lead);
            return {value[47],8'(127+lead),normal[46:24]};
        end
    endfunction

    typedef enum logic [2:0] {IDLE,LOAD,CONVERT,INIT,STREAM,DRAIN,FINISHED} state_t;
    state_t state;
    logic [31:0] row_count, rows_in, rows_out;

    // ---- hidden load and fixed-point conversion ----
    (* ram_style="block" *) logic [127:0] raw [0:319];
    logic [127:0] raw_q;
    logic [8:0] load_index;
    logic [7:0] e_max;
    logic [11:0] conv_index;
    logic conv_valid;
    logic [2:0] conv_lane;
    logic [HB-1:0] h_word [0:15];
    logic [3:0] h_fill;
    logic [7:0] h_addr;
    logic [35:0] h_abs_sum;
    (* ram_style="ultra" *) logic [16*HB-1:0] hcache [0:159];
    logic [16*HB-1:0] hq;
    logic bad_hidden;
    wire hfire=hidden_valid && hidden_ready;
    assign hidden_ready=resetn && state==LOAD;
    logic [7:0] beat_max;
    always_comb begin
        beat_max=0;
        for (integer i=0;i<8;i++) if (hidden_data[16*i+7 +:8]>beat_max) beat_max=hidden_data[16*i+7 +:8];
    end
    // Conversion pipeline (once per token): c1 element, c2 shift, c3 magnitude, then sign and store.
    wire [15:0] conv_element=raw_q[16*conv_lane +:16];
    logic [15:0] c1_element;
    logic c1_valid, c2_valid, c3_valid, c2_sign, c3_sign, c2_bad;
    logic [7:0] c2_mant;
    logic signed [9:0] c2_shift;
    logic [HB-2:0] c3_mag;
    wire [7:0] c1_exp=c1_element[14:7]==0 ? 8'd1 : c1_element[14:7];
    logic [HB-2:0] conv_mag;
    always_comb begin
        if (c2_shift>=0) conv_mag=(HB-1)'(c2_mant)<<c2_shift;
        else if (c2_shift<-10'sd9) conv_mag=0;
        else conv_mag=(HB-1)'((9'(c2_mant)+(9'd1<<(-c2_shift-1)))>>(-c2_shift));
    end
    wire [HB-1:0] conv_h=c3_sign ? -{1'b0,c3_mag} : {1'b0,c3_mag};

    // ---- stream: header beat then 160 data beats per row ----
    logic [7:0] pos;                  // 0 header, 1..160 data
    logic [15:0] meta_s, meta_e;
    wire wfire=weight_valid && weight_ready;
    wire [7:0] next_pos=wfire ? (pos==160 ? 8'd0 : pos+8'd1) : pos;
    wire [7:0] h_read=next_pos==0 ? 8'd0 : next_pos-8'd1;
    always_ff @(posedge clk) begin
        if (hfire) raw[load_index]<=hidden_data;
        raw_q<=raw[conv_index[11:3]];
        if (state==CONVERT && c3_valid && h_fill==15)
            hcache[h_addr]<={conv_h,h_word[14],h_word[13],h_word[12],h_word[11],h_word[10],h_word[9],h_word[8],
                             h_word[7],h_word[6],h_word[5],h_word[4],h_word[3],h_word[2],h_word[1],h_word[0]};
        hq<=hcache[h_read];
    end

    // Dot pipeline: s0 operands, s1 products, s2 sums of four, s3 accumulate.
    logic v0,v1,v2,last0,last1,last2;
    logic signed [7:0] q0 [MACW];
    logic signed [HB-1:0] h0 [MACW];
    logic signed [31:0] p1 [MACW];
    logic [10:0] a1;
    logic signed [33:0] g2 [GROUPS];
    logic half;                       // MACW=8: which half of the beat
    logic [10:0] a2;
    logic [31:0] meta0, meta1, meta2;
    logic signed [47:0] acc;
    logic [18:0] abs_acc;
    // Result queue to the bound unit (two entries; credits include lasts in flight).
    logic signed [47:0] rq_d [2];
    logic [18:0] rq_q1 [2];
    logic [31:0] rq_meta [2];
    logic [1:0] rq_count;
    logic rq_head;
    wire [2:0] lasts_in_flight=3'(last0 && v0)+3'(last1 && v1)+3'(last2 && v2);
    wire stream_ok=resetn && state==STREAM && rows_in<row_count &&
                   (3'(rq_count)+lasts_in_flight<3'd2 || pos!=160);
    assign weight_ready=stream_ok && (MACW==16 || pos==0 || half);
    // A data beat is processed in one cycle (MACW=16) or two (MACW=8, ready on the second).
    wire data_fire=weight_valid && stream_ok && pos!=0;
    wire beat_done=data_fire && (MACW==16 || half);
    logic signed [33:0] sum16;
    logic [10:0] abs16;
    always_comb begin
        sum16=0;
        for (integer g=0;g<GROUPS;g++) sum16+=g2[g];
        abs16=a2;
    end
    wire push=v2 && last2;
    logic pop;

    // ---- bound unit: one FP32 operation at a time ----
    typedef enum logic [3:0] {B_IDLE,B_N,B_A1,B_A2,B_T1,B_T2,B_T3,B_B,B_P,B_S,B_M,B_U,B_L,B_DECIDE} bstate_t;
    bstate_t bstate;
    logic [31:0] scale_f, delta, n_bound, cur_s, cur_e, cur_df, cur_q1f;
    logic [31:0] fa, fb, r_t, r_a, r_t1, r_b, r_sl, r_m, r_u, r_l;
    logic fmul, fgo, fbusy;
    logic [5:0] fvalid;
    fp32_partial_t fpart;
    fp32_add_ordered_t ford;
    fp32_add_input_t falign;
    fp32_partial_t fsum;
    fp32_round_input_t fprep;
    fp32_shift_round_t fshift;
    logic [31:0] fresult;
    logic fdone;
    logic fop_mul [6];
    always_ff @(posedge clk) begin
        if (!resetn) begin fvalid<=0; fdone<=0; end
        else begin
            fdone<=0;
            fvalid<={fvalid[4:0],fgo};
            if (fgo) begin
                fop_mul[0]<=fmul;
                if (fmul) fpart<=fp32_mul_partial(fa,fb); else ford<=fp32_order_add(fa,fb);
            end
            // add: order -> align -> finish -> prepare -> shift -> pack
            // mul: partial -> (wait) -> (wait) -> prepare -> shift -> pack
            for (integer i=1;i<6;i++) fop_mul[i]<=fop_mul[i-1];
            if (fvalid[0]) begin falign<=fp32_align_add(ford); end
            if (fvalid[1]) begin fsum<=fop_mul[1] ? fpart : fp32_finish_add(falign); end
            if (fvalid[2]) fprep<=fp32_prepare_round(fsum);
            if (fvalid[3]) fshift<=fp32_shift_round(fprep);
            if (fvalid[4]) begin fresult<=fp32_pack_round(fshift); fdone<=1; end
        end
    end
    assign fbusy=fvalid!=0 || fgo;

    // ---- candidate buffer ----
    logic [CAND-1:0] slot_valid;
    logic [31:0] slot_row [CAND];
    logic [31:0] slot_ukey [CAND];
    logic [CW-1:0] sweep;
    logic [CW:0] free_index;
    always_comb begin
        free_index=CAND;
        for (integer i=CAND-1;i>=0;i--) if (!slot_valid[i]) free_index=(CW+1)'(i);
    end
    assign cand_valid=slot_valid[cand_index];
    assign cand_row=slot_row[cand_index];
    assign cand_ukey=slot_ukey[cand_index];
    assign streaming=state==STREAM;
    assign lb=local_lb>global_lb ? local_lb : global_lb;
    logic [CW:0] occupancy;
    always_comb begin
        occupancy=0;
        for (integer i=0;i<CAND;i++) occupancy+=slot_valid[i];
    end

    wire [31:0] u_key=order_key(r_u), l_key=order_key(r_l);
    wire [31:0] new_local=l_key>local_lb ? l_key : local_lb;
    wire [31:0] new_lb=new_local>global_lb ? new_local : global_lb;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; overflow<=0; invalid<=0;
            local_lb<=NEG_INF_KEY; slot_valid<=0; sweep<=0; rq_count<=0; rq_head<=0;
            v0<=0; v1<=0; v2<=0; last0<=0; last1<=0; last2<=0; pos<=0;
            bstate<=B_IDLE; fgo<=0; kept_rows<=0; peak_candidates<=0; local_best_row<=0;
            rows_in<=0; rows_out<=0; row_count<=0; acc<=0; abs_acc<=0;
        end else begin
            fgo<=0;
            // Sweep: free one stale slot per cycle.
            sweep<=sweep+1'b1;
            if (slot_valid[sweep] && slot_ukey[sweep]<lb && !(bstate==B_DECIDE)) slot_valid[sweep]<=0;
            if (32'(occupancy)>peak_candidates) peak_candidates<=32'(occupancy);
            if (start && !busy) begin
                busy<=1; done<=0; overflow<=0; invalid<=0; local_lb<=NEG_INF_KEY; slot_valid<=0;
                row_count<=rows; rows_in<=0; rows_out<=0; kept_rows<=0; peak_candidates<=0;
                load_index<=0; e_max<=0; pos<=0; acc<=0; abs_acc<=0; rq_count<=0; rq_head<=0;
                v0<=0; v1<=0; v2<=0; bstate<=B_IDLE; half<=0;
                state<=LOAD;
            end
            case (state)
                LOAD: if (hfire) begin
                    load_index<=load_index+1;
                    if (beat_max>e_max) e_max<=beat_max;
                    if (load_index==319) begin
                        state<=CONVERT; conv_index<=0; conv_valid<=0; h_fill<=0; h_addr<=0; h_abs_sum<=0;
                        c1_valid<=0; c2_valid<=0; c3_valid<=0;
                    end
                end
                CONVERT: begin
                    // conv_index addresses raw this cycle; the element is processed next cycle.
                    conv_valid<=conv_index<2560;
                    conv_lane<=conv_index[2:0];
                    if (conv_index<2560) conv_index<=conv_index+1;
                    c1_valid<=conv_valid; c1_element<=conv_element;
                    c2_valid<=c1_valid; c2_sign<=c1_element[15]; c2_bad<=c1_element[14:7]==8'hff;
                    c2_mant<={c1_element[14:7]!=0,c1_element[6:0]};
                    c2_shift<=$signed({2'b0,c1_exp})-$signed({2'b0,e_max})+10'(HB-9);
                    c3_valid<=c2_valid; c3_sign<=c2_sign; c3_mag<=conv_mag;
                    if (c2_valid && c2_bad) invalid<=1;
                    if (c3_valid) begin
                        h_word[h_fill]<=conv_h;
                        h_abs_sum<=h_abs_sum+36'(c3_mag);
                        if (h_fill==15) h_addr<=h_addr+1;
                        h_fill<=h_fill+1;
                    end
                    if (conv_index==2560 && !conv_valid && !c1_valid && !c2_valid && !c3_valid) begin
                        // e_max: 2^-F = 2^(e_max-149) and delta = 2^(e_max-150) must be normal FP32.
                        if (e_max<HB || e_max==8'hff) invalid<=1;
                        scale_f<={1'b0,8'(e_max-8'(HB-2)),23'd0};
                        delta<={1'b0,8'(e_max-8'(HB-1)),23'd0};
                        state<=INIT;
                    end
                end
                INIT: if (invalid) state<=FINISHED;
                    else if (bstate==B_IDLE) bstate<=B_N;
                STREAM: if (rows_out==row_count && rq_count==0 && !v0 && !v1 && !v2 && bstate==B_IDLE)
                    state<=FINISHED;
                FINISHED: begin busy<=0; done<=1; state<=IDLE; end
                default: ;
            endcase
            // Stream position and dot pipeline.
            if (wfire) begin
                pos<=next_pos;
                if (pos==0) begin meta_s<=weight_data[15:0]; meta_e<=weight_data[31:16]; end
                if (pos==160) rows_in<=rows_in+1;
            end
            v0<=data_fire; last0<=beat_done && pos==160;
            if (data_fire) begin
                for (integer k=0;k<MACW;k++) begin
                    q0[k]<=weight_data[8*(k+(MACW==8 && half ? 8 : 0)) +:8];
                    h0[k]<=hq[HB*(k+(MACW==8 && half ? 8 : 0)) +:HB];
                end
                meta0<={meta_e,meta_s};
                if (MACW==8) half<=!half;
            end
            v1<=v0; last1<=last0; meta1<=meta0;
            if (v0) begin
                logic [10:0] abs_sum;
                abs_sum=0;
                for (integer k=0;k<MACW;k++) begin
                    p1[k]<=32'(q0[k])*32'(h0[k]);
                    abs_sum+=11'($unsigned(q0[k][7] ? -q0[k] : q0[k]));
                end
                a1<=abs_sum;
            end
            v2<=v1; last2<=last1; meta2<=meta1;
            if (v1) begin
                for (integer g=0;g<GROUPS;g++) g2[g]<=34'(p1[4*g])+34'(p1[4*g+1])+34'(p1[4*g+2])+34'(p1[4*g+3]);
                a2<=a1;
            end
            pop=0;
            if (v2) begin
                if (last2) begin
                    rq_d[rq_head^rq_count[0]]<=acc+48'(sum16);
                    rq_q1[rq_head^rq_count[0]]<=abs_acc+19'(abs16);
                    rq_meta[rq_head^rq_count[0]]<=meta2;
                    acc<=0; abs_acc<=0;
                end else begin
                    acc<=acc+48'(sum16); abs_acc<=abs_acc+19'(abs16);
                end
            end
            // Bound sequence.
            case (bstate)
                B_N: if (!fbusy && !fdone) begin
                        fa<=int_to_fp32(48'(h_abs_sum)+48'd1280); fb<=scale_f; fmul<=1; fgo<=1;
                    end else if (fdone) begin n_bound<=fresult; bstate<=B_IDLE; state<=STREAM; end
                B_IDLE: if (state==STREAM && rq_count!=0) begin
                        cur_df<=int_to_fp32(rq_d[rq_head]); cur_q1f<=int_to_fp32(48'(rq_q1[rq_head]));
                        cur_s<={rq_meta[rq_head][15:0],16'd0}; cur_e<={rq_meta[rq_head][31:16],16'd0};
                        pop=1; bstate<=B_A1;
                    end
                B_A1: if (!fbusy && !fdone) begin fa<=cur_df; fb<=cur_s; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_t<=fresult; bstate<=B_A2; end
                B_A2: if (!fbusy && !fdone) begin fa<=r_t; fb<=scale_f; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_a<=fresult; bstate<=B_T1; end
                B_T1: if (!fbusy && !fdone) begin fa<=cur_q1f; fb<=cur_s; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_t<=fresult; bstate<=B_T2; end
                B_T2: if (!fbusy && !fdone) begin fa<=r_t; fb<=delta; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_t1<=fresult; bstate<=B_T3; end
                B_T3: if (!fbusy && !fdone) begin fa<=cur_e; fb<=n_bound; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_t<=fresult; bstate<=B_B; end
                B_B: if (!fbusy && !fdone) begin fa<=r_t1; fb<=r_t; fmul<=0; fgo<=1; end
                    else if (fdone) begin r_b<=fresult; bstate<=B_P; end
                B_P: if (!fbusy && !fdone) begin fa<={1'b0,r_a[30:0]}; fb<=r_b; fmul<=0; fgo<=1; end
                    else if (fdone) begin r_t<=fresult; bstate<=B_S; end
                B_S: if (!fbusy && !fdone) begin fa<=r_t; fb<=32'h3c800000; fmul<=1; fgo<=1; end
                    else if (fdone) begin r_sl<=fresult; bstate<=B_M; end
                B_M: if (!fbusy && !fdone) begin fa<=r_b; fb<=r_sl; fmul<=0; fgo<=1; end
                    else if (fdone) begin r_m<=fresult; bstate<=B_U; end
                B_U: if (!fbusy && !fdone) begin fa<=r_a; fb<=r_m; fmul<=0; fgo<=1; end
                    else if (fdone) begin r_u<=fresult; bstate<=B_L; end
                B_L: if (!fbusy && !fdone) begin fa<=r_a; fb<={~r_m[31],r_m[30:0]}; fmul<=0; fgo<=1; end
                    else if (fdone) begin r_l<=fresult; bstate<=B_DECIDE; end
                B_DECIDE: begin
                    if (nonfinite(r_a) || nonfinite(r_b) || nonfinite(r_u) || nonfinite(r_l)) invalid<=1;
                    local_lb<=new_local;
                    if (l_key>local_lb || rows_out==0) local_best_row<=rows_out;
                    if (u_key>=new_lb) begin
                        if (free_index==CAND) overflow<=1;
                        else begin
                            slot_valid[free_index[CW-1:0]]<=1;
                            slot_row[free_index[CW-1:0]]<=rows_out;
                            slot_ukey[free_index[CW-1:0]]<=u_key;
                            kept_rows<=kept_rows+1;
                        end
                    end
                    rows_out<=rows_out+1;
                    bstate<=B_IDLE;
                end
                default: ;
            endcase
            // Queue bookkeeping.
            if (push || pop) begin
                rq_count<=rq_count+(push ? 2'd1 : 2'd0)-(pop ? 2'd1 : 2'd0);
                if (pop) rq_head<=!rq_head;
            end
        end
    end
endmodule
