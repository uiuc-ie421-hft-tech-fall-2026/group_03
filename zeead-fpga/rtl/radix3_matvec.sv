`timescale 1ns / 1ps
// Cache signed activations, then accept 80 radix-3 weights per clock.
// Every weight row is padded to ceil(columns/80)*16 bytes with zero trits.
// Integer row sums retain the baseline's exact arithmetic; scaling stays outside.
module radix3_matvec #(
    parameter integer MAX_COLS=6912,
    parameter integer MAX_ROWS=6912,
    parameter string MUL_STYLE="dsp" // see ternary_dot
) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic [15:0] cmd_cols,cmd_rows,
    input logic cmd_int16,
    output logic busy,done,
    output logic [3:0] errors,
    input logic [127:0] activation_data,
    input logic activation_valid,activation_last,
    output logic activation_ready,
    input logic [127:0] weight_data,
    input logic weight_valid,weight_last,
    output logic weight_ready,
    output wire signed [31:0] result_data,
    output wire result_valid,result_last,
    input logic result_ready
);
    localparam integer CACHE_WORDS=(MAX_COLS+79)/80;
    localparam integer INDEX_W=$clog2(CACHE_WORDS)<1 ? 1 : $clog2(CACHE_WORDS);
    (* ram_style="block" *) logic [1279:0] activation_memory[0:CACHE_WORDS-1];
    logic [1279:0] activation_parts,cached_activations;
    wire [1279:0] assembled;
    wire [255:0] expanded_int8;
    logic int16_mode,loaded,weights_complete,setup_pending;
    logic [15:0] rows,load_beats,load_beat,weight_row,result_row,chunks;
    logic [11:0] column_groups;
    logic [INDEX_W-1:0] load_chunk,column_chunk;
    logic [3:0] load_part;
    logic [6:0] final_terms;
    wire load_fire=activation_valid && activation_ready;
    wire weight_fire=weight_valid && weight_ready;
    wire load_end=load_beat==load_beats-1;
    wire load_chunk_end=load_part==(int16_mode ? 9 : 4);
    wire row_end=column_chunk==chunks-1;
    wire matrix_end=row_end && weight_row==rows-1;
    wire decoder_ready,decoded_valid,decoded_last,decoded_error,dot_ready,dot_error;
    wire stage_ready;
    wire [159:0] decoded_codes;
    wire [79:0] padding_error;
    logic stage_valid,stage_last;
    logic [159:0] stage_codes;
    logic [1279:0] stage_activations;
    assign stage_ready=resetn && (!stage_valid || dot_ready);
    assign cmd_ready=resetn && !busy;
    assign activation_ready=resetn && busy && !setup_pending && !loaded;
    assign weight_ready=resetn && busy && loaded && !weights_complete && decoder_ready;
    assign result_last=result_row==rows-1;
    for(genvar lane=0;lane<16;lane++) begin : expand
        assign expanded_int8[lane*16+:16]={{8{activation_data[lane*8+7]}},activation_data[lane*8+:8]};
    end
    // Ten 128-bit banks assemble an 80-element group. The partial last group
    // explicitly fills unloaded banks with zero, even after a longer command.
    for(genvar part=0;part<10;part++) begin : assemble
        wire [3:0] slot=int16_mode ? 4'(part) : 4'(part/2);
        wire [127:0] data=int16_mode ? activation_data : expanded_int8[(part%2)*128+:128];
        always_ff @(posedge clk)
            if(load_fire && load_part==slot) activation_parts[part*128+:128]<=data;
        assign assembled[part*128+:128]=load_part==slot ? data :
                    load_part>slot ? activation_parts[part*128+:128] : 128'd0;
    end
    always_ff @(posedge clk) begin
        if(load_fire && (load_chunk_end || load_end)) activation_memory[load_chunk]<=assembled;
        if(weight_fire) cached_activations<=activation_memory[column_chunk];
    end
    radix3_decode decoder(
        .clk(clk),.resetn(resetn),.in_data(weight_data),
        .in_valid(weight_valid && busy && loaded && !weights_complete),
        .in_last(row_end),.in_ready(decoder_ready),.out_codes(decoded_codes),
        .out_valid(decoded_valid),.out_last(decoded_last),.out_error(decoded_error),.out_ready(stage_ready)
    );
    always_ff @(posedge clk) begin
        if (!resetn) stage_valid<=0;
        else if (stage_ready) begin
            stage_valid<=decoded_valid;
            if (decoded_valid) begin
                stage_codes<=decoded_codes;
                stage_activations<=cached_activations;
                stage_last<=decoded_last;
            end
        end
    end
    for(genvar lane=0;lane<80;lane++) begin : check_padding
        assign padding_error[lane]=decoded_last && final_terms!=0 && lane>=final_terms && decoded_codes[lane*2+:2]!=1;
    end
    // Unused upper lanes are constants and synthesize away; preserve the proven
    // power-of-two reduction topology without reassociating floating operations.
    // With MUL_STYLE="lut" the dot leaves those 48 lanes out itself (ACTIVE_LANES).
    ternary_dot #(.LANES(128),.ACT_W(16),.MUL_STYLE(MUL_STYLE),.ACTIVE_LANES(80)) dot(
        .clk(clk),.resetn(resetn),.in_valid(stage_valid),.in_ready(dot_ready),
        .in_activations({768'd0,stage_activations}),.in_weights({{48{2'd1}},stage_codes}),
        .in_last(stage_last),.out_valid(result_valid),.out_ready(result_ready),
        .out_sum(result_data),.out_error(dot_error)
    );
    always_ff @(posedge clk) begin
        if(!resetn) begin
            busy<=0;done<=0;errors<=0;int16_mode<=0;loaded<=0;weights_complete<=0;
            setup_pending<=0;column_groups<=0;
            rows<=0;load_beats<=0;load_beat<=0;weight_row<=0;result_row<=0;chunks<=0;
            load_chunk<=0;column_chunk<=0;load_part<=0;final_terms<=0;
        end else begin
            done<=0;
            if(cmd_valid && cmd_ready) begin
                rows<=cmd_rows;int16_mode<=cmd_int16;
                load_beats<=cmd_int16 ? cmd_cols>>3 : cmd_cols>>4;
                // Valid commands have columns divisible by 16. Register this
                // smaller quotient before the constant divide by five.
                column_groups<=cmd_cols[15:4];
                errors<=0;loaded<=0;weights_complete<=0;load_beat<=0;
                weight_row<=0;result_row<=0;load_chunk<=0;column_chunk<=0;load_part<=0;
                if(cmd_cols==0 || cmd_cols>MAX_COLS || cmd_cols[3:0]!=0 || cmd_rows==0 || cmd_rows>MAX_ROWS) begin
                    errors<=1;done<=1;
                end else begin busy<=1;setup_pending<=1;end
            end
            if(setup_pending) begin
                chunks<=16'(({1'b0,column_groups}+13'd4)/13'd5);
                final_terms<=7'((column_groups%12'd5)<<4);
                setup_pending<=0;
            end
            if(load_fire) begin
                load_beat<=load_beat+1;
                if(activation_last!=load_end) errors[1]<=1;
                if(load_end) loaded<=1;
                if(load_chunk_end) begin load_part<=0;load_chunk<=load_chunk+1;end
                else load_part<=load_part+1;
            end
            if(weight_fire) begin
                if(weight_last!=matrix_end) errors[2]<=1;
                if(row_end) begin column_chunk<=0;weight_row<=weight_row+1;end
                else column_chunk<=column_chunk+1;
                if(matrix_end) weights_complete<=1;
            end
            if(decoded_valid && stage_ready && (decoded_error || (|padding_error))) errors[3]<=1;
            if(result_valid) begin
                if(dot_error) errors[3]<=1;
                if(result_ready) begin
                    result_row<=result_row+1;
                    if(result_last) begin busy<=0;done<=1;end
                end
            end
        end
    end
endmodule
