`timescale 1ns / 1ps
module radix3_matvec_timing(
    input logic clk,resetn,cmd_valid,
    input logic [15:0] cmd_cols,cmd_rows,
    input logic cmd_int16,
    input logic [127:0] activation_data,weight_data,
    input logic activation_valid,activation_last,weight_valid,weight_last,result_ready,
    output logic cmd_ready,busy,done,activation_ready,weight_ready,result_valid,result_last,
    output logic [3:0] errors,
    output logic signed [31:0] result_data
);
    logic rst_q,cmd_q,mode_q,av_q,al_q,wv_q,wl_q,rr_q;
    logic [15:0] cols_q,rows_q;
    logic [127:0] a_q,w_q;
    wire cr_d,b_d,d_d,ar_d,wr_d,rv_d,rl_d;
    wire [3:0] e_d;
    wire signed [31:0] r_d;
    always_ff @(posedge clk) begin
        rst_q<=resetn;cmd_q<=cmd_valid;mode_q<=cmd_int16;av_q<=activation_valid;al_q<=activation_last;
        wv_q<=weight_valid;wl_q<=weight_last;rr_q<=result_ready;cols_q<=cmd_cols;rows_q<=cmd_rows;
        a_q<=activation_data;w_q<=weight_data;
        cmd_ready<=cr_d;busy<=b_d;done<=d_d;activation_ready<=ar_d;weight_ready<=wr_d;
        result_valid<=rv_d;result_last<=rl_d;errors<=e_d;result_data<=r_d;
    end
    radix3_matvec dut(.clk(clk),.resetn(rst_q),.cmd_valid(cmd_q),.cmd_ready(cr_d),.cmd_cols(cols_q),.cmd_rows(rows_q),
        .cmd_int16(mode_q),.busy(b_d),.done(d_d),.errors(e_d),.activation_data(a_q),.activation_valid(av_q),
        .activation_last(al_q),.activation_ready(ar_d),.weight_data(w_q),.weight_valid(wv_q),.weight_last(wl_q),
        .weight_ready(wr_d),.result_data(r_d),.result_valid(rv_d),.result_last(rl_d),.result_ready(rr_q));
endmodule
