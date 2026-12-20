`timescale 1ns / 1ps
// One token: resident embedding -> all decoder layers -> final RMSNorm.
// Parent owns all shared engines for this command, including context clear.
// This controller does not yet select logits or own prompt/output token queues.
module decoder_controller (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic cmd_clear,
    input logic [31:0] cmd_token,
    input logic [12:0] cmd_position,
    input logic ack,
    output logic busy,done,faulted,
    output logic [5:0] errors, // descriptor, order, embedding, layer, norm, needs clear
    output logic [1:0] embedding_errors,
    output logic [5:0] layer_errors,
    output logic [6:0] norm_errors,
    output logic [5:0] active_stage,completed_layers,
    output logic stage_done,
    output logic [12:0] valid_tokens,
    output logic [31:0] cycles,
    output logic [39:0] result_addr,
    output logic emb_cmd_valid,
    input logic emb_cmd_ready,
    output logic [31:0] emb_token,
    output logic [39:0] emb_y_addr,
    output logic emb_ack,
    input logic emb_done,
    input logic [1:0] emb_result_errors,
    output logic layer_cmd_valid,
    input logic layer_cmd_ready,
    output logic layer_clear,
    output logic [5:0] layer_index,
    output logic [12:0] layer_position,
    output logic [39:0] layer_x_addr,layer_y_addr,layer_workspace_addr,
    output logic layer_ack,
    input logic layer_done,
    input logic [5:0] layer_result_errors,
    output logic vec_cmd_valid,
    input logic vec_cmd_ready,
    output logic [2:0] vec_op,
    output logic [15:0] vec_length,
    output logic [31:0] vec_epsilon,
    output logic [39:0] vec_a_addr,vec_b_addr,vec_y_addr,
    output logic vec_ack,
    input logic vec_done,
    input logic [6:0] vec_result_errors
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    import bitnet_layer_pkg::*;
    localparam logic [39:0] PING=SCRATCH_BASE+'h40000;
    localparam logic [39:0] PONG=SCRATCH_BASE+'h42000;
    localparam logic [39:0] RESULT=SCRATCH_BASE+'h44000;
    localparam integer FINAL_STAGE=N_LAYERS+1;
    typedef enum logic [2:0] {IDLE,PREPARE,ISSUE,WAIT_CHILD,DRAIN,FINISH} state_t;
    state_t state;
    logic clearing;
    logic [31:0] token;
    logic [12:0] position;
    wire use_embedding=!clearing && active_stage==0;
    wire use_layer=clearing || (active_stage>0 && active_stage<=N_LAYERS);
    wire use_norm=!clearing && active_stage==FINAL_STAGE;
    wire child_ready=use_embedding ? emb_cmd_ready : use_layer ? layer_cmd_ready : vec_cmd_ready;
    wire child_done=use_embedding ? emb_done : use_layer ? layer_done : vec_done;
    wire child_error=use_embedding ? |emb_result_errors : use_layer ? |layer_result_errors : |vec_result_errors;
    wire acknowledging=state==PREPARE || state==DRAIN;
    assign cmd_ready=resetn && state==IDLE;
    assign busy=state!=IDLE;
    assign result_addr=RESULT;
    assign emb_cmd_valid=state==ISSUE && use_embedding;
    assign emb_ack=acknowledging && use_embedding;
    assign emb_token=token;
    assign emb_y_addr=PING;
    assign layer_cmd_valid=state==ISSUE && use_layer;
    assign layer_ack=acknowledging && use_layer;
    assign layer_clear=clearing;
    assign layer_index=clearing ? 6'd0 : active_stage-6'd1;
    assign layer_position=position;
    assign layer_x_addr=layer_index[0] ? PONG : PING;
    assign layer_y_addr=layer_index[0] ? PING : PONG;
    assign layer_workspace_addr=SCRATCH_BASE;
    assign vec_cmd_valid=state==ISSUE && use_norm;
    assign vec_ack=acknowledging && use_norm;
    assign vec_op=3'd4;
    assign vec_length=HIDDEN_DIM;
    assign vec_epsilon=32'h3727c5ac;
    assign vec_a_addr=(N_LAYERS%2) ? PONG : PING;
    assign vec_b_addr=DDR_BASE+FINAL_NORM_OFFSET;
    assign vec_y_addr=RESULT;

    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; done<=0; faulted<=0; errors<=0;
            embedding_errors<=0; layer_errors<=0; norm_errors<=0;
            active_stage<=0; completed_layers<=0; stage_done<=0;
            valid_tokens<=0; cycles<=0; clearing<=0; token<=0; position<=0;
        end else begin
            stage_done<=0;
            if(ack && state==IDLE) begin
                done<=0; errors<=0; embedding_errors<=0; layer_errors<=0; norm_errors<=0;
            end
            if(busy) cycles<=cycles+1;
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; embedding_errors<=0; layer_errors<=0; norm_errors<=0;
                    active_stage<=0; completed_layers<=0; cycles<=0;
                    clearing<=cmd_clear; token<=cmd_token; position<=cmd_position;
                    if(cmd_clear) state<=PREPARE;
                    else if(faulted) begin errors<=32; done<=1; end
                    else if(cmd_token>=VOCAB_SIZE || cmd_position>=MAX_CONTEXT_LEN) begin errors<=1; done<=1; end
                    else if(cmd_position!=valid_tokens) begin errors<=2; done<=1; end
                    else state<=PREPARE;
                end
                PREPARE: state<=ISSUE;
                ISSUE: if(child_ready) state<=WAIT_CHILD;
                WAIT_CHILD: if(child_done) begin
                    if(child_error) begin
                        faulted<=1;
                        if(use_embedding) begin errors<=4; embedding_errors<=emb_result_errors; end
                        else if(use_layer) begin errors<=8; layer_errors<=layer_result_errors; end
                        else begin errors<=16; norm_errors<=vec_result_errors; end
                    end else if(!clearing) begin
                        stage_done<=1;
                        if(use_layer) completed_layers<=completed_layers+1;
                    end
                    state<=DRAIN;
                end
                DRAIN: begin
                    if(errors!=0) state<=FINISH;
                    else if(clearing) begin valid_tokens<=0; faulted<=0; state<=FINISH; end
                    else if(use_norm) begin valid_tokens<=position+1; state<=FINISH; end
                    else begin active_stage<=active_stage+1; state<=PREPARE; end
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
