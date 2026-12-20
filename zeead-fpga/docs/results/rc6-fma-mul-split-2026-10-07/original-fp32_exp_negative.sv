`timescale 1ns / 1ps
// Nonpositive FP32 exponential with the pinned SLEEF xexpf rounding sequence.
// Algorithm/constants adapted from SLEEF 5a1d179df9cf652951b59010a2d2075372d67f68.
// Copyright Naoki Shibata and contributors 2010 - 2024.
// Boost Software License 1.0: see third_party/sleef/LICENSE.txt.
module fp32_exp_negative (
    input logic clk,resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_value,
    output logic out_valid,
    input logic out_ready,
    output logic [31:0] out_value,
    output logic out_error
);
    import bitnet_fp32_pkg::*;
    typedef enum logic [2:0] {IDLE,ISSUE,WAIT_FMA,RANGE,EMIT} state_t;
    state_t state;
    logic [3:0] operation;
    logic [31:0] input_q, q_float, residual, polynomial, square;
    logic [7:0] power;
    logic [31:0] operand_a,operand_b,operand_c,fma_value;
    logic fma_ready,fma_valid;
    logic [7:0] scale_exponent;
    fp32_partial_t integer_q;
    fp32_fma fused (
        .clk(clk),.resetn(resetn),.in_valid(state==ISSUE),.in_ready(fma_ready),
        .in_a(operand_a),.in_b(operand_b),.in_c(operand_c),
        .out_valid(fma_valid),.out_ready(state==WAIT_FMA),.out_value(fma_value)
    );
    always_comb begin
        operand_a=0; operand_b=0; operand_c=0;
        scale_exponent=8'd127-(operation==11 ? (({1'b0,power}+9'd1)>>1) : ({1'b0,power}>>1));
        integer_q='{special:1'b0,value:32'd0,sign:power!=0,
                    exponent:12'sd150,significand:{44'd0,power}};
        case (operation)
            0: begin operand_a=input_q; operand_b=32'h3fb8aa3b; end
            1: begin operand_a=q_float; operand_b=32'hbf317200; operand_c=input_q; end
            2: begin operand_a=q_float; operand_b=32'hb5bfbe8e; operand_c=residual; end
            3: begin operand_a=32'h39502bda; operand_b=residual; operand_c=32'h3ab696c9; end
            4: begin operand_a=polynomial; operand_b=residual; operand_c=32'h3c0888a6; end
            5: begin operand_a=polynomial; operand_b=residual; operand_c=32'h3d2aaa7a; end
            6: begin operand_a=polynomial; operand_b=residual; operand_c=32'h3e2aaaab; end
            7: begin operand_a=polynomial; operand_b=residual; operand_c=32'h3f000000; end
            8: begin operand_a=residual; operand_b=residual; end
            9: begin operand_a=square; operand_b=polynomial; operand_c=residual; end
            10: begin operand_a=32'h3f800000; operand_b=polynomial; operand_c=32'h3f800000; end
            11,12: begin operand_a=polynomial; operand_b={1'b0,scale_exponent,23'd0}; end
            default: begin end
        endcase
    end
    assign in_ready=resetn && state==IDLE;
    assign out_valid=resetn && state==EMIT;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; operation<=0; input_q<=0; q_float<=0;
            residual<=0; polynomial<=0; square<=0; power<=0;
            out_value<=0; out_error<=0;
        end else case (state)
            IDLE: if (in_valid) begin
                operation<=0; out_error<=0; input_q<=in_value;
                if (fp32_is_nan(in_value) || (!in_value[31] && in_value[30:0]!=0)) begin
                    out_value<=FP32_QNAN; out_error<=1; state<=EMIT;
                end else if (in_value[30:0]==0) begin
                    out_value<=32'h3f800000; state<=EMIT;
                end else if (in_value[30:0]>=31'h42d00000) begin
                    out_value<=0; state<=EMIT;
                end else state<=ISSUE;
            end
            ISSUE: if (fma_ready) state<=WAIT_FMA;
            WAIT_FMA: if (fma_valid) begin
                operation<=operation+1;
                state<=ISSUE;
                case (operation)
                    0: begin
                        // |x*log2(e)| < 151. Round the FP32 value to nearest-even
                        // integer, then encode the negative integer in a separate cycle.
                        if (fma_value[30:23]<126) power<=0;
                        else power<=8'(fp32_round_shift({40'd0,1'b1,fma_value[22:0]},
                                                       13'sd150-13'({5'd0,fma_value[30:23]})));
                        state<=RANGE;
                    end
                    1,2: residual<=fma_value;
                    8: square<=fma_value;
                    12: begin out_value<=fma_value; state<=EMIT; end
                    default: polynomial<=fma_value;
                endcase
            end
            RANGE: begin q_float<=fp32_round(integer_q); state<=ISSUE; end
            EMIT: if (out_ready) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
