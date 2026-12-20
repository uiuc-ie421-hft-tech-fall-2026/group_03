`timescale 1ns / 1ps
// Row-major ternary matrix x signed int8/int16 vector. Cache once, then consume
// one 128-bit weight beat (64 trits) per cycle. Columns are multiples of 64;
// dimensions cover all seven ternary projections in each target-model layer.
// The result stream contains one signed int32 sum per row. Scaling is separate.
module ternary_matvec #(
    parameter integer MAX_COLS = 6912,
    parameter integer MAX_ROWS = 6912,
    parameter string MUL_STYLE="dsp" // see ternary_dot
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [15:0] cmd_cols, cmd_rows,
    input logic cmd_int16, // little-endian int16 coefficients; otherwise int8
    output logic busy, done,
    output logic [3:0] errors, // dimension, activation last, weight last, trit
    input logic [127:0] activation_data,
    input logic activation_valid, activation_last,
    output logic activation_ready,
    input logic [127:0] weight_data,
    input logic weight_valid, weight_last,
    output logic weight_ready,
    output logic signed [31:0] result_data,
    output logic result_valid, result_last,
    input logic result_ready
);
    localparam integer CACHE_WORDS = (MAX_COLS+63)/64;
    localparam integer INDEX_W = $clog2(CACHE_WORDS) < 1 ? 1 : $clog2(CACHE_WORDS);
    (* ram_style = "block" *) logic [1023:0] activation_memory [0:CACHE_WORDS-1];
    logic [895:0] activation_parts;
    logic [1023:0] cached_activations;
    logic [255:0] expanded_int8;
    logic int16_mode;
    logic [127:0] held_weights;
    logic stage_valid, stage_last, dot_ready, dot_error;
    logic loaded, weights_complete;
    logic [15:0] columns, rows, load_beat, weight_row, result_row;
    logic [INDEX_W-1:0] column_chunk;
    wire load_fire = activation_valid && activation_ready;
    wire weight_fire = weight_valid && weight_ready;
    wire load_end = load_beat == (int16_mode ? (columns >> 3) : (columns >> 4))-1;
    wire row_end = column_chunk == (columns >> 6)-1;
    wire matrix_end = row_end && weight_row == rows-1;

    assign cmd_ready = resetn && !busy;
    assign activation_ready = resetn && busy && !loaded;
    assign weight_ready = resetn && busy && loaded && !weights_complete && (!stage_valid || dot_ready);
    assign result_last = result_row == rows-1;

    for (genvar lane=0;lane<16;lane++) begin : expand_int8
        assign expanded_int8[lane*16 +: 16] = {{8{activation_data[lane*8+7]}},activation_data[lane*8 +: 8]};
    end

    // No reset on RAM or its data registers: only valid state is reset. The
    // synchronous read joins the weight beat in an elastic register so both
    // operands remain paired when the result consumer applies backpressure.
    always_ff @(posedge clk) begin
        if (load_fire) begin
            if (int16_mode) begin
                case (load_beat[2:0])
                    0: activation_parts[127:0] <= activation_data;
                    1: activation_parts[255:128] <= activation_data;
                    2: activation_parts[383:256] <= activation_data;
                    3: activation_parts[511:384] <= activation_data;
                    4: activation_parts[639:512] <= activation_data;
                    5: activation_parts[767:640] <= activation_data;
                    6: activation_parts[895:768] <= activation_data;
                    7: activation_memory[load_beat >> 3] <= {activation_data, activation_parts};
                endcase
            end else begin
                case (load_beat[1:0])
                    0: activation_parts[255:0] <= expanded_int8;
                    1: activation_parts[511:256] <= expanded_int8;
                    2: activation_parts[767:512] <= expanded_int8;
                    3: activation_memory[load_beat >> 2] <= {expanded_int8, activation_parts[767:0]};
                endcase
            end
        end
        if (weight_fire) begin
            cached_activations <= activation_memory[column_chunk];
            held_weights <= weight_data;
        end
    end
    ternary_dot #(.LANES(64), .ACT_W(16), .MUL_STYLE(MUL_STYLE)) dot (
        .clk(clk), .resetn(resetn), .in_valid(stage_valid), .in_ready(dot_ready),
        .in_activations(cached_activations), .in_weights(held_weights), .in_last(stage_last),
        .out_valid(result_valid), .out_ready(result_ready), .out_sum(result_data), .out_error(dot_error)
    );
    always_ff @(posedge clk) begin
        if (!resetn) begin
            busy <= 0; done <= 0; errors <= 0; int16_mode <= 0;
            stage_valid <= 0; stage_last <= 0; loaded <= 0; weights_complete <= 0;
            columns <= 0; rows <= 0; load_beat <= 0; column_chunk <= 0; weight_row <= 0; result_row <= 0;
        end else begin
            done <= 0;
            if (cmd_valid && cmd_ready) begin
                columns <= cmd_cols; rows <= cmd_rows; int16_mode <= cmd_int16;
                load_beat <= 0; column_chunk <= 0; weight_row <= 0; result_row <= 0;
                errors <= 0; loaded <= 0; weights_complete <= 0;
                if (cmd_cols == 0 || cmd_cols > MAX_COLS || cmd_cols[5:0] != 0 ||
                    cmd_rows == 0 || cmd_rows > MAX_ROWS) begin
                    errors <= 1; done <= 1;
                end else busy <= 1;
            end
            if (!stage_valid || dot_ready) begin
                stage_valid <= weight_fire;
                if (weight_fire) stage_last <= row_end;
            end
            if (load_fire) begin
                load_beat <= load_beat + 1;
                if (activation_last != load_end) errors[1] <= 1;
                if (load_end) loaded <= 1;
            end
            if (weight_fire) begin
                if (weight_last != matrix_end) errors[2] <= 1;
                if (row_end) begin column_chunk <= 0; weight_row <= weight_row + 1; end
                else column_chunk <= column_chunk + 1;
                if (matrix_end) weights_complete <= 1;
            end
            if (result_valid) begin
                if (dot_error) errors[3] <= 1;
                if (result_ready) begin
                    result_row <= result_row + 1;
                    if (result_last) begin busy <= 0; done <= 1; end
                end
            end
        end
    end
endmodule
