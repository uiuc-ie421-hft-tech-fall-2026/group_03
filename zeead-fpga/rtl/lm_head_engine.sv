`timescale 1ns / 1ps
// Cache one hidden vector and stream contiguous vocabulary rows through the
// exact dot core. Logits are always exposed for diagnostics; a DMA wrapper may
// consume/discard them when only argmax is requested. No DDR transactions here.
module lm_head_engine (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [31:0] cmd_first_row, cmd_rows,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors, // descriptor, input markers, arithmetic
    output logic [31:0] selected_token, completed_rows,
    output logic [15:0] selected_logit,
    input logic [127:0] hidden_data,
    input logic hidden_valid, hidden_last,
    output logic hidden_ready,
    input logic [127:0] weight_data,
    input logic weight_valid, weight_last,
    output logic weight_ready,
    output logic [15:0] logit_data,
    output logic [31:0] logit_index,
    output logic logit_valid, logit_last,
    input logic logit_ready
);
    import bitnet_model_pkg::VOCAB_SIZE;
    typedef enum logic [1:0] {IDLE,LOAD_HIDDEN,START_STREAM,STREAM} state_t;
    state_t state;
    logic [31:0] first_row, rows, best_index, input_rows, produced_rows;
    logic [15:0] best_value;
    logic best_valid;
    logic [8:0] load_index, word_index;
    (* ram_style="block" *) logic [127:0] cache [0:319];
    logic [127:0] hidden_q;
    logic dot_ready,dot_input_ready,dot_output_valid,dot_output_ready;
    logic [1:0] dot_errors;
    logic [15:0] dot_result;
    wire hfire=hidden_valid && hidden_ready;
    wire wfire=weight_valid && weight_ready;
    wire lfire=logit_valid && logit_ready;
    wire ofire=dot_output_valid && dot_output_ready;
    wire last_word=word_index==319;
    // Read the next hidden beat as the current weight beat is accepted.
    // The wrap to zero handles consecutive rows with no BRAM read bubble.
    wire [8:0] read_address=wfire ? (last_word ? 9'd0 : word_index+9'd1) : word_index;
    wire [32:0] requested_end={1'b0,cmd_first_row}+{1'b0,cmd_rows};
    assign cmd_ready=resetn && !busy;
    assign hidden_ready=resetn && state==LOAD_HIDDEN;
    assign weight_ready=resetn && state==STREAM && dot_input_ready;
    assign dot_output_ready=state==STREAM && (!logit_valid || logit_ready);

    function automatic logic greater(input logic [15:0] a,b);
        if (a[14:0]==0 && b[14:0]==0) greater=0; // signed zeros tie
        else if (a[15]!=b[15]) greater=!a[15];
        else greater=a[15] ? a[14:0]<b[14:0] : a[14:0]>b[14:0];
    endfunction

    lm_head_stream_dot dot (
        .clk(clk),.resetn(resetn),.cmd_valid(state==START_STREAM),.cmd_ready(dot_ready),
        .cmd_rows(rows),.busy(),.in_hidden(hidden_q),.in_weight(weight_data),
        .in_valid(weight_valid && state==STREAM),.in_last(last_word),.in_ready(dot_input_ready),
        .out_valid(dot_output_valid),.out_ready(dot_output_ready),
        .out_result(dot_result),.out_errors(dot_errors)
    );
    always_ff @(posedge clk) begin
        if (hfire) cache[load_index]<=hidden_data;
        hidden_q<=cache[read_address];
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0;
            selected_token<=32'hffffffff; selected_logit<=0; completed_rows<=0;
            first_row<=0; rows<=0; best_index<=0; best_value<=0; best_valid<=0;
            load_index<=0; word_index<=0; input_rows<=0; produced_rows<=0;
            logit_data<=0; logit_index<=0; logit_last<=0; logit_valid<=0;
        end else if (cmd_valid && cmd_ready) begin
            first_row<=cmd_first_row; rows<=cmd_rows; completed_rows<=0;
            done<=0; errors<=0; selected_token<=32'hffffffff; selected_logit<=0;
            best_valid<=0; load_index<=0; word_index<=0; input_rows<=0; produced_rows<=0;
            logit_valid<=0;
            if (cmd_rows==0 || cmd_first_row>=VOCAB_SIZE || requested_end>VOCAB_SIZE) begin
                done<=1; errors<=1;
            end else begin busy<=1; state<=LOAD_HIDDEN; end
        end else if (busy) begin
            if(hfire) begin
                load_index<=load_index+1;
                if(hidden_last!=(load_index==319)) errors[1]<=1;
                if(load_index==319) state<=START_STREAM;
            end
            if(wfire) begin
                word_index<=last_word ? 9'd0 : word_index+9'd1;
                if(weight_last!=(last_word && input_rows==rows-1)) errors[1]<=1;
                if(last_word) input_rows<=input_rows+1;
            end
            if(lfire) logit_valid<=0;
            if(ofire) begin
                logit_data<=dot_result;
                logit_index<=first_row+produced_rows;
                logit_last<=produced_rows==rows-1;
                logit_valid<=1;
                produced_rows<=produced_rows+1;
                if(dot_errors[0]) errors[1]<=1;
                if(dot_errors[1]) errors[2]<=1;
                if(dot_errors==0 && (!best_valid || greater(dot_result,best_value))) begin
                    best_value<=dot_result; best_index<=first_row+produced_rows; best_valid<=1;
                end
            end
            case(state)
                START_STREAM: if(dot_ready) state<=STREAM;
                STREAM: if(lfire) begin
                    completed_rows<=completed_rows+1;
                    if(logit_last) begin
                        if(errors==0 && best_valid) begin
                            selected_token<=best_index; selected_logit<=best_value;
                        end
                        busy<=0; done<=1; state<=IDLE;
                    end
                end
                default: ;
            endcase
        end else if(ack) done<=0;
    end
endmodule
