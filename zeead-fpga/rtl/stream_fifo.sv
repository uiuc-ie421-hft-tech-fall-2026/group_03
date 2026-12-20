`timescale 1ns / 1ps
// First-word-fall-through FIFO over a synchronous RAM (URAM): one
// read-latency cycle into a two-entry output stage, so out_valid/out_data come
// from registers and a full-rate stream passes at one word per cycle.
// clear empties it; it must not be used while a stream is in flight.
module stream_fifo #(parameter integer W=129, DEPTH=4096) (
    input logic clk, resetn, clear,
    input logic [W-1:0] in_data,
    input logic in_valid,
    output logic in_ready,
    output logic [W-1:0] out_data,
    output logic out_valid,
    input logic out_ready,
    output logic empty
);
    localparam integer AW=$clog2(DEPTH);
    (* ram_style="ultra" *) logic [W-1:0] memory [0:DEPTH-1];
    logic [AW:0] write_count, read_count;     // RAM pointers with wrap bit
    logic [W-1:0] ram_q;
    logic ram_q_valid;
    logic [W-1:0] stage [0:1];
    logic [1:0] stage_count;
    logic stage_head;
    wire [AW:0] ram_used=write_count-read_count;
    wire push=in_valid && in_ready;
    wire pop=out_valid && out_ready;
    // Read the RAM when the output stage can take the word after the in-flight one.
    wire fetch=ram_used!=0 && (2'(stage_count)+2'(ram_q_valid)-2'(pop))<2'd2;
    assign in_ready=resetn && !clear && ram_used!=(AW+1)'(DEPTH);
    assign out_valid=stage_count!=0;
    assign out_data=stage[stage_head];
    assign empty=ram_used==0 && !ram_q_valid && stage_count==0;
    always_ff @(posedge clk) begin
        if (push) memory[write_count[AW-1:0]]<=in_data;
        if (fetch) ram_q<=memory[read_count[AW-1:0]];
    end
    always_ff @(posedge clk) begin
        if (!resetn || clear) begin
            write_count<=0; read_count<=0; ram_q_valid<=0; stage_count<=0; stage_head<=0;
        end else begin
            if (push) write_count<=write_count+1'b1;
            if (fetch) read_count<=read_count+1'b1;
            ram_q_valid<=fetch;
            if (ram_q_valid) stage[stage_head^pop^(stage_count-(pop ? 2'd1 : 2'd0)==2'd1)]<=ram_q;
            if (pop) stage_head<=!stage_head;
            stage_count<=stage_count+(ram_q_valid ? 2'd1 : 2'd0)-(pop ? 2'd1 : 2'd0);
        end
    end
endmodule
