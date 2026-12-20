`timescale 1ns / 1ps
// Cache a BF16 vector while reducing absmax, then replay it through ActQuant.
// Output contains eight little-endian int16 coefficients per beat and a common
// binary shift. No activation buffer is written to DDR. Nonfinite elements
// contribute zero and poison the command; all expected traffic still drains.
module bf16_quantizer #(
    parameter integer MAX_COLS=6912
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [15:0] cmd_cols,
    output logic busy, done,
    output logic [2:0] errors, // dimensions, input last marker, invalid element
    input logic [127:0] in_data,
    input logic in_valid,in_last,
    output logic in_ready,
    output logic [127:0] out_data,
    output logic out_valid,out_last,
    input logic out_ready,
    output logic signed [8:0] out_shift
);
    typedef enum logic [3:0] {IDLE,LOAD,LOAD_DRAIN,PARAM_SEND,PARAM_WAIT,PRIME,PREFILL,RUN,DRAIN} state_t;
    state_t state;
    (* ram_style="block" *) logic [127:0] memory[0:(MAX_COLS+7)/8-1];
    logic [127:0] read_q,word_q;
    logic [15:0] columns,load_beat,issued;
    logic [14:0] maximum,element_maximum[0:7];
    logic [14:0] pair_maximum[0:3],quad_maximum[0:1],beat_maximum;
    logic pair_valid,quad_valid,beat_valid;
    logic pair_last,quad_last,beat_last;
    logic [7:0] bad_elements;
    logic param_ready,param_valid,param_error;
    logic [31:0] param_scale,scale_q;
    logic signed [8:0] param_shift;
    logic [7:0] param_bank,bank_q;
    logic element_ready,coefficient_valid,coefficient_ready,coefficient_last,coefficient_error;
    logic signed [15:0] coefficient;
    logic [2:0] pack_count;
    wire load_fire=in_valid && in_ready;
    wire load_end=load_beat==(columns>>3)-1;
    wire issue_fire=state==RUN && element_ready;
    wire issue_last=issued==columns-1;
    localparam integer MEMORY_ADDR_W=$clog2((MAX_COLS+7)/8);
    wire prefetch=issue_fire && issued[2:0]==6 && (issued>>3)+1<(columns>>3);
    wire [MEMORY_ADDR_W-1:0] read_address=state==PRIME ? MEMORY_ADDR_W'(0) : MEMORY_ADDR_W'((issued>>3)+1);
    for (genvar lane=0;lane<8;lane++) begin : max_values
        assign bad_elements[lane]=in_data[lane*16+7 +:8]==255;
        assign element_maximum[lane]=bad_elements[lane] ? 15'd0 : in_data[lane*16 +:15];
    end
    for (genvar pair=0;pair<4;pair++) begin : max_pair
        always_ff @(posedge clk)
            if (load_fire)
                pair_maximum[pair]<=element_maximum[2*pair]>element_maximum[2*pair+1]
                    ? element_maximum[2*pair] : element_maximum[2*pair+1];
    end
    for (genvar quad=0;quad<2;quad++) begin : max_quad
        always_ff @(posedge clk)
            if (pair_valid)
                quad_maximum[quad]<=pair_maximum[2*quad]>pair_maximum[2*quad+1]
                    ? pair_maximum[2*quad] : pair_maximum[2*quad+1];
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            pair_valid<=0; quad_valid<=0; beat_valid<=0;
        end else begin
            pair_valid<=load_fire;
            quad_valid<=pair_valid;
            beat_valid<=quad_valid;
            if (load_fire) pair_last<=load_end;
            if (pair_valid) quad_last<=pair_last;
            if (quad_valid) begin
                beat_maximum<=quad_maximum[0]>quad_maximum[1] ? quad_maximum[0] : quad_maximum[1];
                beat_last<=quad_last;
            end
        end
    end
    assign cmd_ready=resetn && !busy;
    assign in_ready=resetn && state==LOAD;
    assign coefficient_ready=!out_valid || out_ready;
    always_ff @(posedge clk) begin
        if (load_fire) memory[load_beat]<=in_data;
        // One synchronous read port with an address mux. Separate constant and
        // variable memory reads prevent Vivado from inferring this block RAM.
        if (state==PRIME || prefetch) read_q<=memory[read_address];
        if (state==PREFILL || (issue_fire && issued[2:0]==7 && !issue_last)) word_q<=read_q;
    end
    bf16_quant_params params (
        .clk(clk),.resetn(resetn),.in_valid(state==PARAM_SEND),.in_ready(param_ready),.in_maximum(maximum),
        .out_valid(param_valid),.out_ready(state==PARAM_WAIT),.out_scale(param_scale),.out_shift(param_shift),
        .out_bank(param_bank),.out_error(param_error)
    );
    bf16_quant_element element (
        .clk(clk),.resetn(resetn),.in_valid(state==RUN),.in_ready(element_ready),
        .in_value(word_q[issued[2:0]*16 +:16]),.in_scale(scale_q),.in_bank(bank_q),.in_last(issue_last),.in_error(1'b0),
        .out_valid(coefficient_valid),.out_ready(coefficient_ready),.out_coefficient(coefficient),.out_q(),
        .out_last(coefficient_last),.out_error(coefficient_error)
    );
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0;
            columns<=0; load_beat<=0; issued<=0; maximum<=0; scale_q<=0; bank_q<=0;
            out_shift<=0; out_data<=0; out_valid<=0; out_last<=0; pack_count<=0;
        end else begin
            done<=0;
            if (cmd_valid && cmd_ready) begin
                columns<=cmd_cols; load_beat<=0; issued<=0; maximum<=0; errors<=0; out_shift<=0;
                if (cmd_cols==0 || cmd_cols>MAX_COLS || cmd_cols[5:0]!=0) begin done<=1; errors<=1; end
                else begin busy<=1; state<=LOAD; end
            end
            if (load_fire) begin
                load_beat<=load_beat+1;
                if (|bad_elements) errors[2]<=1;
                if (in_last!=load_end) errors[1]<=1;
                if (load_end) state<=LOAD_DRAIN;
            end
            if (beat_valid) begin
                if (beat_maximum>maximum) maximum<=beat_maximum;
                if (beat_last) state<=PARAM_SEND;
            end
            if (out_valid && out_ready) begin
                out_valid<=0;
                if (out_last) begin busy<=0; done<=1; state<=IDLE; end
            end
            if (coefficient_valid && coefficient_ready) begin
                if (coefficient_error) errors[2]<=1;
                if (pack_count==0) out_data<={112'd0,coefficient};
                else out_data[pack_count*16 +:16]<=coefficient;
                if (pack_count==7 || coefficient_last) begin
                    out_valid<=1; out_last<=coefficient_last; pack_count<=0;
                end else pack_count<=pack_count+1;
            end
            case (state)
                PARAM_SEND: if (param_ready) state<=PARAM_WAIT;
                PARAM_WAIT: if (param_valid) begin
                    scale_q<=param_scale; bank_q<=param_bank; out_shift<=param_shift;
                    if (param_error) errors[2]<=1;
                    state<=PRIME;
                end
                PRIME: state<=PREFILL;
                PREFILL: state<=RUN;
                RUN: if (issue_fire) begin
                    issued<=issued+1;
                    if (issue_last) state<=DRAIN;
                end
                default: ;
            endcase
        end
    end
endmodule
