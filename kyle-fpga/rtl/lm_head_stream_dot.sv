`timescale 1ns / 1ps
// Exact eight-lane BF16 dot over 320 beats per row. The accumulator belongs to
// the current input row. Two LUTRAM accumulator banks let the completed row
// pass through a serialized exact column tree while the next row accumulates.
module lm_head_stream_dot (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [31:0] cmd_rows,
    output logic busy,
    input logic [127:0] in_hidden, in_weight,
    input logic in_valid, in_last,
    output logic in_ready,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_result,
    output logic [1:0] out_errors // row marker, operand/model range
);
    typedef enum logic [3:0] {FIN_IDLE,FIN_READ,FIN_PAIR,FIN_HALF,FIN_COLUMN,
                              FIN_FOLD,FIN_ROUND,FIN_WAIT,FIN_OUTPUT} fin_state_t;
    fin_state_t fin_state;
    logic [31:0] rows,accepted_rows,emitted_rows;
    logic [8:0] count;
    logic [3:0] valid,first_pipe,last_pipe,marker_pipe;
    logic bad_stage1,bad_stage2,bad_stage3,accum_bad,final_bad;
    logic accum_marker,final_marker;
    logic [127:0] hidden_operand,weight_operand;
    (* use_dsp="yes" *) logic [15:0] product [0:7];
    logic [8:0] shift [0:7];
    logic [7:0] sign0,sign1,sign2,bad_code;
    logic [15:0] product1 [0:7];
    logic [8:0] shift1 [0:7];
    logic [47:0] shifted_product [0:7];
    logic [3:0] shifted_bin [0:7];
    // Adjacent 32-bit columns have opposite parity. Each lane/parity RAM
    // holds both rows: the update read shares its write address, while the
    // second asynchronous port reads the completed row for the finalizer.
    logic even_valid0 [0:7][0:4],odd_valid0 [0:7][0:4];
    logic even_valid1 [0:7][0:4],odd_valid1 [0:7][0:4];
    logic write_bank,final_bank;
    logic [3:0] final_column;
    wire [3:0] even_index [0:7],odd_index [0:7];
    wire [31:0] even_chunk [0:7],odd_chunk [0:7];
    wire [3:0] even_address [0:7],odd_address [0:7];
    wire [3:0] final_address={final_bank,final_column[3:1]};
    wire signed [41:0] even_update_read [0:7],odd_update_read [0:7];
    wire signed [41:0] even_final_read [0:7],odd_final_read [0:7];
    wire signed [41:0] even_base [0:7],odd_base [0:7];
    (* use_dsp="yes" *) wire signed [41:0] even_next [0:7],odd_next [0:7];
    wire signed [41:0] final_even [0:7],final_odd [0:7];
    logic signed [41:0] final_operand [0:7];
    (* use_dsp="yes" *) logic signed [42:0] pairs [0:3];
    (* use_dsp="yes" *) logic signed [43:0] halves [0:1];
    (* use_dsp="yes" *) logic signed [44:0] columns [0:9];
    logic [319:0] assembled;
    wire signed [314:0] total=assembled[314:0];
    logic [3:0] column_index;
    logic signed [12:0] carry;
    wire signed [44:0] folded=columns[column_index]+{{32{carry[12]}},carry};
    logic round_ready,round_valid;
    logic [15:0] round_value;
    wire fire=in_valid && in_ready;
    wire finalizer_available=fin_state==FIN_IDLE ||
                             (fin_state==FIN_OUTPUT && out_ready);
    assign cmd_ready=resetn && !busy;
    // The final beat reserves the only finalizer/output slot. A blocked output
    // may hold that beat, but cannot corrupt the row being accumulated.
    assign in_ready=resetn && busy && accepted_rows<rows &&
                    (count!=9'd319 || finalizer_available);
    lm_head_round rounder (
        .clk(clk),.resetn(resetn),.in_valid(fin_state==FIN_ROUND),.in_ready(round_ready),
        .in_sum(total),.out_valid(round_valid),.out_ready(1'b1),.out_value(round_value)
    );
    for(genvar i=0;i<8;i++) begin : operands
        // One write/read address for the update path; a second read-only
        // address for finalization. Bin addresses five through seven per row
        // are never written or selected.
        (* ram_style="distributed" *) logic signed [41:0] even_mem [0:15],odd_mem [0:15];
        wire [15:0] a=hidden_operand[i*16 +:16];
        wire [15:0] b=weight_operand[i*16 +:16];
        assign bad_code[i]=a[14:7]==8'hff ||
                           (b[14:0]!=0 && (b[14:7]<8'd97 || b[14:7]>8'd130));
        assign even_index[i]={1'b0,shifted_bin[i][3:1]}+4'(shifted_bin[i][0]);
        assign odd_index[i]={1'b0,shifted_bin[i][3:1]};
        assign even_chunk[i]=shifted_bin[i][0] ? {16'd0,shifted_product[i][47:32]} : shifted_product[i][31:0];
        assign odd_chunk[i]=shifted_bin[i][0] ? shifted_product[i][31:0] : {16'd0,shifted_product[i][47:32]};
        assign even_address[i]={write_bank,even_index[i][2:0]};
        assign odd_address[i]={write_bank,odd_index[i][2:0]};
        assign even_update_read[i]=even_mem[even_address[i]];
        assign odd_update_read[i]=odd_mem[odd_address[i]];
        assign even_final_read[i]=even_mem[final_address];
        assign odd_final_read[i]=odd_mem[final_address];
        assign even_base[i]=!first_pipe[3] && (write_bank ? even_valid1[i][even_index[i]] : even_valid0[i][even_index[i]]) ?
                            even_update_read[i] : 42'sd0;
        assign odd_base[i]=!first_pipe[3] && (write_bank ? odd_valid1[i][odd_index[i]] : odd_valid0[i][odd_index[i]]) ?
                           odd_update_read[i] : 42'sd0;
        assign even_next[i]=sign2[i] ? even_base[i]-$signed({10'd0,even_chunk[i]}) :
                                      even_base[i]+$signed({10'd0,even_chunk[i]});
        assign odd_next[i]=sign2[i] ? odd_base[i]-$signed({10'd0,odd_chunk[i]}) :
                                     odd_base[i]+$signed({10'd0,odd_chunk[i]});
        always_ff @(posedge clk) begin
            if(resetn && busy && valid[3]) begin
                if(even_index[i]<5 && even_chunk[i]!=0) begin
                    even_mem[even_address[i]]<=even_next[i];
                end
                if(odd_index[i]<5 && odd_chunk[i]!=0) begin
                    odd_mem[odd_address[i]]<=odd_next[i];
                end
            end
        end
        assign final_even[i]=final_bank ?
            (even_valid1[i][final_column[3:1]] ? even_final_read[i] : 42'sd0) :
            (even_valid0[i][final_column[3:1]] ? even_final_read[i] : 42'sd0);
        assign final_odd[i]=final_bank ?
            (odd_valid1[i][final_column[3:1]] ? odd_final_read[i] : 42'sd0) :
            (odd_valid0[i][final_column[3:1]] ? odd_final_read[i] : 42'sd0);
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            busy<=0; rows<=0; accepted_rows<=0; emitted_rows<=0; count<=0;
            valid<=0; first_pipe<=0; last_pipe<=0; marker_pipe<=0;
            bad_stage1<=0; bad_stage2<=0; bad_stage3<=0;
            accum_bad<=0; final_bad<=0; accum_marker<=0; final_marker<=0;
            fin_state<=FIN_IDLE;
            out_valid<=0; out_result<=0; out_errors<=0;
            assembled<=0; column_index<=0; final_column<=0; carry<=0;
            write_bank<=0; final_bank<=0;
            for(integer i=0;i<8;i++) begin
                product[i]<=0; shift[i]<=0; product1[i]<=0; shift1[i]<=0;
                shifted_product[i]<=0; shifted_bin[i]<=0;
                sign0[i]<=0; sign1[i]<=0; sign2[i]<=0;
                final_operand[i]<=0;
                for(integer j=0;j<5;j++) begin
                    even_valid0[i][j]<=0; odd_valid0[i][j]<=0;
                    even_valid1[i][j]<=0; odd_valid1[i][j]<=0;
                end
            end
            for(integer i=0;i<4;i++) pairs[i]<=0;
            for(integer i=0;i<2;i++) halves[i]<=0;
            for(integer j=0;j<10;j++) columns[j]<=0;
        end else if (cmd_valid && cmd_ready) begin
            busy<=cmd_rows!=0; rows<=cmd_rows; accepted_rows<=0; emitted_rows<=0;
            count<=0; valid<=0; first_pipe<=0; last_pipe<=0; marker_pipe<=0;
            accum_bad<=0; final_bad<=0; accum_marker<=0; final_marker<=0;
            fin_state<=FIN_IDLE; out_valid<=0;
            write_bank<=0; final_bank<=0; final_column<=0;
            for(integer i=0;i<8;i++) for(integer j=0;j<5;j++) begin
                even_valid0[i][j]<=0; odd_valid0[i][j]<=0;
                even_valid1[i][j]<=0; odd_valid1[i][j]<=0;
            end
        end else if (busy) begin
            valid<={valid[2:0],fire};
            first_pipe<={first_pipe[2:0],fire && count==0};
            last_pipe<={last_pipe[2:0],fire && count==9'd319};
            marker_pipe<={marker_pipe[2:0],fire && (in_last!=(count==9'd319))};
            if(fire) begin
                hidden_operand<=in_hidden; weight_operand<=in_weight;
                count<=count==9'd319 ? 9'd0 : count+9'd1;
                if(count==9'd319) accepted_rows<=accepted_rows+1;
            end
            if(valid[0]) bad_stage1<=|bad_code;
            if(valid[1]) bad_stage2<=bad_stage1;
            if(valid[2]) bad_stage3<=bad_stage2;
            if(valid[3] && first_pipe[3]) begin
                for(integer i=0;i<8;i++) for(integer j=0;j<5;j++) begin
                    if(write_bank) begin even_valid1[i][j]<=0; odd_valid1[i][j]<=0; end
                    else begin even_valid0[i][j]<=0; odd_valid0[i][j]<=0; end
                end
            end
            if(valid[3] && last_pipe[3]) write_bank<=~write_bank;
            for(integer i=0;i<8;i++) begin : lane
                logic [15:0] a,b;
                logic [7:0] ae,be,am,bm;
                a=hidden_operand[i*16 +:16]; b=weight_operand[i*16 +:16];
                ae=a[14:7]; be=b[14:7];
                am={ae!=0,a[6:0]}; bm={be!=0,b[6:0]};
                if(valid[0]) begin
                    sign0[i]<=a[15]^b[15];
                    product[i]<=bad_code[i] ? 16'd0 : 16'(am)*16'(bm);
                    shift[i]<=bad_code[i] || am==0 || bm==0 ? 9'd0 :
                              (ae==0 ? 9'd1 : {1'b0,ae})+{1'b0,be}-9'd98;
                end
                if(valid[1]) begin
                    product1[i]<=product[i]; shift1[i]<=shift[i];
                    sign1[i]<=sign0[i];
                end
                if(valid[2]) begin
                    shifted_product[i]<=48'(product1[i]) << shift1[i][4:0];
                    shifted_bin[i]<=shift1[i][8:5];
                    sign2[i]<=sign1[i];
                end
                if(valid[3]) begin
                    if(even_index[i]<5 && even_chunk[i]!=0) begin
                        if(write_bank) even_valid1[i][even_index[i]]<=1;
                        else even_valid0[i][even_index[i]]<=1;
                    end
                    if(odd_index[i]<5 && odd_chunk[i]!=0) begin
                        if(write_bank) odd_valid1[i][odd_index[i]]<=1;
                        else odd_valid0[i][odd_index[i]]<=1;
                    end
                end
            end
            if(valid[3]) begin
                if(first_pipe[3]) begin
                    accum_marker<=marker_pipe[3]; accum_bad<=bad_stage3;
                end else begin
                    accum_marker<=accum_marker || marker_pipe[3];
                    accum_bad<=accum_bad || bad_stage3;
                end
            end
            case(fin_state)
                FIN_IDLE: if(valid[3] && last_pipe[3]) begin
                    final_bank<=write_bank; final_column<=0; fin_state<=FIN_READ;
                end
                FIN_READ: begin
                    for(integer i=0;i<8;i++)
                        final_operand[i]<=final_column[0] ? final_odd[i] : final_even[i];
                    if(final_column==0) begin final_marker<=accum_marker; final_bad<=accum_bad; end
                    fin_state<=FIN_PAIR;
                end
                FIN_PAIR: begin
                    for(integer i=0;i<4;i++)
                        pairs[i]<={final_operand[2*i][41],final_operand[2*i]}+
                                  {final_operand[2*i+1][41],final_operand[2*i+1]};
                    fin_state<=FIN_HALF;
                end
                FIN_HALF: begin
                    for(integer i=0;i<2;i++)
                        halves[i]<={pairs[2*i][42],pairs[2*i]}+
                                   {pairs[2*i+1][42],pairs[2*i+1]};
                    fin_state<=FIN_COLUMN;
                end
                FIN_COLUMN: begin
                    columns[final_column]<={halves[0][43],halves[0]}+
                                           {halves[1][43],halves[1]};
                    if(final_column==9) begin
                        column_index<=0; carry<=0; fin_state<=FIN_FOLD;
                    end else begin final_column<=final_column+1; fin_state<=FIN_READ; end
                end
                FIN_FOLD: begin
                    assembled[column_index*32 +:32]<=folded[31:0];
                    carry<=folded[44:32];
                    if(column_index==9) fin_state<=FIN_ROUND;
                    else column_index<=column_index+1;
                end
                FIN_ROUND: if(round_ready) fin_state<=FIN_WAIT;
                FIN_WAIT: if(round_valid) begin
                    out_result<=(final_marker || final_bad) ? 16'h7fc0 : round_value;
                    out_errors<={final_bad,final_marker};
                    out_valid<=1; fin_state<=FIN_OUTPUT;
                end
                FIN_OUTPUT: if(out_ready) begin
                    out_valid<=0; emitted_rows<=emitted_rows+1;
                    fin_state<=FIN_IDLE;
                    if(emitted_rows==rows-1) busy<=0;
                end
            endcase
        end
    end
endmodule
