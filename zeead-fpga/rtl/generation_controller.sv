`timescale 1ns / 1ps
// Owns prompt storage, prefill/decode scheduling and generated-token delivery.
// Child DMA engines report done only after draining all accepted AXI traffic.
module generation_controller #(
    parameter integer CONTEXT=4096,
    parameter integer OUTPUT_DEPTH=16,
    // 1: after a decoder error, leave the decoder un-acked, so its error and
    // sub-error fields (0x604, 0x614, 0x61c) still hold the cause when the host
    // reads them. The host's next command acks it (DEC_PREP, or gc_accept in
    // bitnet_control). 0 (KV260): ack in DEC_DRAIN, which clears them.
    parameter bit LATCH_DECODER_FAULT=0
) (
    input logic clk,resetn,
    input logic append_valid,
    input logic [31:0] append_token,
    output logic append_ready,
    input logic cmd_valid,cmd_clear,
    input logic [12:0] cmd_limit,
    output logic cmd_ready,
    input logic ack,
    output logic busy,done,faulted,
    output logic [3:0] errors, // descriptor, decoder, head, prefix/state mismatch
    output logic [2:0] stop_reason, // 0 none/clear, 1 EOS, 2 limit, 3 capacity, 4 fault
    output logic [12:0] append_position,processing_position,prompt_boundary,generated_count,
    output logic [31:0] cycles,
    output logic output_valid,
    input logic output_ready,
    output logic [31:0] output_token,
    output logic dec_cmd_valid,
    input logic dec_cmd_ready,
    output logic dec_clear,dec_ack,
    output logic [31:0] dec_token,
    output logic [12:0] dec_position,
    input logic dec_done,dec_error,
    input logic [12:0] dec_prefix,
    input logic [39:0] dec_result_addr,
    output logic head_cmd_valid,
    input logic head_cmd_ready,
    output logic head_ack,
    output logic [39:0] head_hidden_addr,
    input logic head_done,head_error,
    input logic [31:0] head_token
);
    localparam integer PTR=$clog2(OUTPUT_DEPTH);
    typedef enum logic [3:0] {IDLE,READ_TOKEN,DEC_PREP,DEC_ISSUE,DEC_WAIT,DEC_DRAIN,
        HEAD_SPACE,HEAD_PREP,HEAD_ISSUE,HEAD_WAIT,HEAD_DRAIN,EMIT,FINISH} state_t;
    state_t state;
    (* ram_style="block" *) logic [16:0] tokens[0:CONTEXT-1];
    (* ram_style="distributed" *) logic [16:0] outputs[0:OUTPUT_DEPTH-1];
    logic [16:0] token_read,selected;
    logic append_write_valid;
    logic [12:0] append_write_addr;
    logic [16:0] append_write_data;
    logic [PTR-1:0] read_ptr,write_ptr;
    logic [PTR:0] output_count;
    logic clearing;
    logic [12:0] limit;
    wire pop=output_valid && output_ready;
    wire push=state==EMIT;
    wire clear_commit=state==DEC_DRAIN && clearing && errors==0;
    wire token_write_enable=resetn && (append_write_valid || push);
    wire [12:0] token_write_addr=append_write_valid ? append_write_addr : append_position;
    wire [16:0] token_write_data=append_write_valid ? append_write_data : selected;
    assign busy=state!=IDLE;
    assign cmd_ready=resetn && state==IDLE;
    assign append_ready=resetn && state==IDLE && !cmd_valid && !faulted &&
        output_count==0 && append_position<CONTEXT && append_token<128256;
    assign output_valid=resetn && output_count!=0;
    assign output_token={15'd0,outputs[read_ptr]};
    assign dec_cmd_valid=state==DEC_ISSUE;
    assign dec_clear=clearing;
    assign dec_ack=state==DEC_PREP || (state==DEC_DRAIN && !(LATCH_DECODER_FAULT && errors==2));
    assign dec_token={15'd0,token_read};
    assign dec_position=processing_position;
    assign head_cmd_valid=state==HEAD_ISSUE;
    assign head_ack=state==HEAD_PREP || state==HEAD_DRAIN;
    assign head_hidden_addr=dec_result_addr;

    // Neither RAM contents nor data registers require reset; validity is owned
    // by cursors/FIFO count. The synchronous token read infers block RAM.
    // Capture the accepted append before writing BRAM. A following start enters
    // READ_TOKEN only after this pending write has committed.
    always_ff @(posedge clk) begin
        if(!resetn) append_write_valid<=0;
        else begin
            append_write_valid<=append_valid && append_ready;
            if(append_valid && append_ready) begin
                append_write_addr<=append_position;
                append_write_data<=append_token[16:0];
            end
        end
    end
    always_ff @(posedge clk) begin
        // One indexed write keeps token storage a true single-write-port BRAM.
        if(token_write_enable) tokens[token_write_addr]<=token_write_data;
        if(state==READ_TOKEN) token_read<=tokens[processing_position];
        if(resetn && push) outputs[write_ptr]<=selected;
    end
    always_ff @(posedge clk) begin
        if(!resetn) begin
            read_ptr<=0; write_ptr<=0; output_count<=0;
        end else if(clear_commit) begin
            read_ptr<=0; write_ptr<=0; output_count<=0;
        end else begin
            if(pop) read_ptr<=read_ptr+1'b1;
            if(push) write_ptr<=write_ptr+1'b1;
            case({push,pop})
                2'b10: output_count<=output_count+1'b1;
                2'b01: output_count<=output_count-1'b1;
                default: ;
            endcase
        end
    end
    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; done<=0; faulted<=0; errors<=0; stop_reason<=0;
            append_position<=0; processing_position<=0; prompt_boundary<=0;
            generated_count<=0; cycles<=0; clearing<=0; limit<=0; selected<=0;
        end else begin
            if(ack && state==IDLE) begin done<=0; if(!faulted) errors<=0; end
            if(busy) cycles<=cycles+1;
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; stop_reason<=0; cycles<=0;
                    clearing<=cmd_clear; limit<=cmd_limit;
                    if(cmd_clear) state<=DEC_PREP;
                    else if(faulted || output_count!=0 || cmd_limit==0 ||
                            processing_position>=append_position || append_position>=CONTEXT) begin
                        done<=1; errors<=1;
                    end else if(dec_prefix!=processing_position) begin
                        done<=1; errors<=8; faulted<=1; stop_reason<=4;
                    end else begin
                        prompt_boundary<=append_position; generated_count<=0; state<=READ_TOKEN;
                    end
                end else if(append_valid && append_ready) begin
                    append_position<=append_position+1'b1; done<=0;
                end
                READ_TOKEN: state<=DEC_PREP;
                DEC_PREP: state<=DEC_ISSUE;
                DEC_ISSUE: if(dec_cmd_ready) state<=DEC_WAIT;
                DEC_WAIT: if(dec_done) begin
                    if(dec_error) begin errors<=2; faulted<=1; stop_reason<=4; end
                    else if(dec_prefix!=(clearing ? 13'd0 : processing_position+13'd1)) begin
                        errors<=8; faulted<=1; stop_reason<=4;
                    end else if(!clearing) processing_position<=processing_position+1'b1;
                    state<=DEC_DRAIN;
                end
                DEC_DRAIN: if(errors!=0) state<=FINISH;
                    else if(clearing) begin
                        append_position<=0; processing_position<=0; prompt_boundary<=0;
                        generated_count<=0; faulted<=0; state<=FINISH;
                    end else if(processing_position<prompt_boundary) state<=READ_TOKEN;
                    else state<=HEAD_SPACE;
                HEAD_SPACE: if(output_count<OUTPUT_DEPTH) state<=HEAD_PREP;
                HEAD_PREP: state<=HEAD_ISSUE;
                HEAD_ISSUE: if(head_cmd_ready) state<=HEAD_WAIT;
                HEAD_WAIT: if(head_done) begin
                    if(head_error || head_token>=128256) begin
                        errors<=4; faulted<=1; stop_reason<=4;
                    end else selected<=head_token[16:0];
                    state<=HEAD_DRAIN;
                end
                HEAD_DRAIN: state<=errors!=0 ? FINISH : EMIT;
                EMIT: begin
                    append_position<=append_position+1'b1;
                    generated_count<=generated_count+1'b1;
                    if(selected==128001 || selected==128009) begin stop_reason<=1; state<=FINISH; end
                    else if(append_position+13'd1==CONTEXT) begin stop_reason<=3; state<=FINISH; end
                    else if(generated_count+13'd1==limit) begin stop_reason<=2; state<=FINISH; end
                    else state<=READ_TOKEN;
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
