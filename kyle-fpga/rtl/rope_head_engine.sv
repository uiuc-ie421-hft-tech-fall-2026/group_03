`timescale 1ns / 1ps
// Rotate 1..25 contiguous 128-element BF16 heads for a sequence position.
// The 128-bit stream matches the AXI stream engines. Coefficients are computed
// in PL once per position and reused across heads and subsequent commands.
module rope_head_engine (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [15:0] cmd_position,
    input logic [5:0] cmd_heads,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors, // descriptor, input last marker, nonfinite output
    input logic [127:0] in_data,
    input logic in_valid,in_last,
    output logic in_ready,
    output logic [127:0] out_data,
    output logic out_valid,out_last,
    input logic out_ready
);
    typedef enum logic [3:0] {IDLE,COEFF_REQ,COEFF_WAIT,LOAD,ISSUE,DRAIN,EMIT} state_t;
    state_t state;
    logic cache_valid;
    logic [11:0] cached_position,position;
    logic [31:0] coefficients[0:63];
    logic [5:0] dimension,head,heads;
    logic [3:0] beat;
    logic [6:0] issued,received;
    logic [1023:0] low,high,result_low,result_high;
    logic coeff_ready,coeff_valid;
    logic [15:0] coeff_cos,coeff_sin;
    rope_coefficients generator (
        .clk(clk),.resetn(resetn),.in_valid(state==COEFF_REQ),.in_ready(coeff_ready),
        .in_position(position),.in_dimension(dimension),.out_valid(coeff_valid),
        .out_ready(state==COEFF_WAIT),.out_cos(coeff_cos),.out_sin(coeff_sin)
    );
    logic pair_ready,pair_valid,pair_last,pair_error;
    logic [15:0] pair_low,pair_high;
    wire pair_fire=state==ISSUE && issued<64 && pair_ready;
    wire [31:0] coefficient=coefficients[issued[5:0]];
    bf16_rope_pair rotation (
        .clk(clk),.resetn(resetn),.in_valid(state==ISSUE && issued<64),.in_ready(pair_ready),
        .in_low(low[issued[5:0]*16+:16]),.in_high(high[issued[5:0]*16+:16]),
        .in_cos(coefficient[15:0]),.in_sin(coefficient[31:16]),.in_last(issued==63),
        .out_valid(pair_valid),.out_ready(state==ISSUE || state==DRAIN),
        .out_low(pair_low),.out_high(pair_high),.out_last(pair_last),.out_error(pair_error)
    );
    assign cmd_ready=resetn && state==IDLE;
    assign in_ready=resetn && state==LOAD;
    assign out_valid=resetn && state==EMIT;
    assign out_last=head==heads-1 && beat==15;
    assign out_data=beat[3] ? result_high[beat[2:0]*128+:128] : result_low[beat[2:0]*128+:128];
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; cache_valid<=0;
            cached_position<=0; position<=0; dimension<=0;
            head<=0; heads<=0; beat<=0; issued<=0; received<=0;
        end else begin
            if (ack) done<=0;
            if (pair_valid && (state==ISSUE || state==DRAIN)) begin
                result_low[received[5:0]*16+:16]<=pair_low;
                result_high[received[5:0]*16+:16]<=pair_high;
                received<=received+1;
                if (pair_error) errors[2]<=1;
                if (pair_last) begin state<=EMIT; beat<=0; end
            end
            case (state)
                IDLE: if (cmd_valid) begin
                    errors<=0; done<=0; head<=0; beat<=0;
                    if (cmd_heads==0 || cmd_heads>25 || cmd_position>=4096) begin
                        errors<=1; done<=1;
                    end else begin
                        heads<=cmd_heads; position<=cmd_position[11:0]; busy<=1;
                        if (cache_valid && cached_position==cmd_position[11:0]) state<=LOAD;
                        else begin cache_valid<=0; dimension<=0; state<=COEFF_REQ; end
                    end
                end
                COEFF_REQ: if (coeff_ready) state<=COEFF_WAIT;
                COEFF_WAIT: if (coeff_valid) begin
                    coefficients[dimension]<={coeff_sin,coeff_cos};
                    if (dimension==63) begin
                        cache_valid<=1; cached_position<=position; state<=LOAD;
                    end else begin dimension<=dimension+1; state<=COEFF_REQ; end
                end
                LOAD: if (in_valid) begin
                    if (beat[3]) high[beat[2:0]*128+:128]<=in_data;
                    else low[beat[2:0]*128+:128]<=in_data;
                    if (in_last!=(beat==15 && head==heads-1)) errors[1]<=1;
                    if (beat==15) begin issued<=0; received<=0; state<=ISSUE; end
                    else beat<=beat+1;
                end
                ISSUE: if (pair_fire) begin
                    issued<=issued+1;
                    if (issued==63) state<=DRAIN;
                end
                DRAIN: ;
                EMIT: if (out_ready) begin
                    if (beat==15) begin
                        if (head==heads-1) begin busy<=0; done<=1; state<=IDLE; end
                        else begin head<=head+1; beat<=0; state<=LOAD; end
                    end else beat<=beat+1;
                end
                default: ;
            endcase
        end
    end
endmodule
