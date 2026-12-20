`timescale 1ns / 1ps
// Append this token's rotated K/V, then evaluate all query heads in PL.
// The parent grants exclusive use of the vector COPY and attention engines.
module multihead_attention_controller #(parameter integer GROUP_HEADS=1) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic cmd_clear,
    input logic [5:0] cmd_layer,
    input logic [12:0] cmd_position,
    input logic [39:0] cmd_q_addr,cmd_k_addr,cmd_v_addr,cmd_y_addr,
    input logic ack,
    output logic busy,done,faulted,
    output logic [3:0] errors, // descriptor, cache failure, attention failure, needs clear
    output logic [2:0] cache_errors,
    output logic [6:0] copy_errors,
    output logic [5:0] attention_errors,completed_heads,
    output logic [3:0] completed_copies,
    output logic [31:0] cycles,
    output logic copy_cmd_valid,
    input logic copy_cmd_ready,
    output logic [39:0] copy_src_addr,copy_dst_addr,
    output logic [15:0] copy_length,
    output logic copy_ack,
    input logic copy_done,
    input logic [6:0] copy_result_errors,
    output logic attn_cmd_valid,
    input logic attn_cmd_ready,
    output logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr,
    output logic [12:0] attn_tokens,attn_position,
    output logic attn_ack,
    input logic attn_done,
    input logic [5:0] attn_result_errors
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    initial if(GROUP_HEADS!=1 && GROUP_HEADS!=2 && GROUP_HEADS!=4)
        $fatal(1,"Attention group must divide the four queries per KV head");
    localparam integer HEAD_BYTES=HEAD_DIM*2;
    localparam integer QUERY_BYTES=N_HEADS*HEAD_BYTES;
    localparam logic [40:0] CACHE_BASE=DDR_BASE+KV_OFFSET;
    localparam logic [40:0] CACHE_LIMIT=CACHE_BASE+KV_BYTES;
    typedef enum logic [3:0] {IDLE,CACHE_PREPARE,CACHE_ISSUE,CACHE_WAIT,
        LOOKUP_PREPARE,LOOKUP_ISSUE,LOOKUP_WAIT,ATTN_PREPARE,ATTN_ISSUE,ATTN_WAIT,FINISH} state_t;
    state_t state;
    logic clearing;
    logic [5:0] layer,head;
    logic [12:0] position;
    logic [39:0] q_addr,k_addr,v_addr,y_addr;
    logic cache_ready,cache_done,lookup_valid;
    logic [2:0] cache_result_errors;
    logic [6:0] cache_copy_errors;
    logic [3:0] cache_completed_copies;
    logic [39:0] lookup_k_addr,lookup_v_addr;
    logic [12:0] lookup_tokens;
    wire cache_ack=state==CACHE_PREPARE || state==LOOKUP_PREPARE || state==FINISH;
    wire cache_valid=state==CACHE_ISSUE || state==LOOKUP_ISSUE;
    wire [1:0] cache_op=clearing ? 2'd2 : state==LOOKUP_ISSUE ? 2'd1 : 2'd0;
    // Validate the captured descriptor in CACHE_PREPARE, after the parent has
    // released its workspace-to-Q/Y address path at the command handshake.
    wire [40:0] q_end={1'b0,q_addr}+QUERY_BYTES;
    wire [40:0] y_end={1'b0,y_addr}+QUERY_BYTES;
    wire valid_buffers=q_addr[3:0]==0 && y_addr[3:0]==0 &&
        {1'b0,q_addr}>=DDR_BASE && q_end<=DDR_LIMIT &&
        (q_end<=CACHE_BASE || {1'b0,q_addr}>=CACHE_LIMIT) &&
        {1'b0,y_addr}>=SCRATCH_BASE && y_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        (y_addr==q_addr || y_end<={1'b0,q_addr} || {1'b0,y_addr}>=q_end);
    kv_cache_controller cache (
        .clk(clk),.resetn(resetn),.cmd_valid(cache_valid),.cmd_ready(cache_ready),
        .cmd_op(cache_op),.cmd_layer(layer),.cmd_q_head(head),.cmd_position(position),
        .cmd_k_addr(k_addr),.cmd_v_addr(v_addr),.ack(cache_ack),.busy(),.done(cache_done),
        .errors(cache_result_errors),.copy_errors(cache_copy_errors),
        .completed_copies(cache_completed_copies),.cycles(),.lookup_valid(lookup_valid),
        .lookup_k_addr(lookup_k_addr),.lookup_v_addr(lookup_v_addr),.lookup_tokens(lookup_tokens),
        .copy_cmd_valid(copy_cmd_valid),.copy_cmd_ready(copy_cmd_ready),
        .copy_src_addr(copy_src_addr),.copy_dst_addr(copy_dst_addr),.copy_length(copy_length),
        .copy_ack(copy_ack),.copy_done(copy_done),.copy_result_errors(copy_result_errors)
    );
    assign cmd_ready=state==IDLE;
    assign busy=state!=IDLE;
    assign attn_cmd_valid=state==ATTN_ISSUE;
    assign attn_ack=state==ATTN_PREPARE || state==FINISH;

    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; clearing<=0; layer<=0; head<=0; position<=0;
            q_addr<=0; k_addr<=0; v_addr<=0; y_addr<=0;
            done<=0; errors<=0; faulted<=0; cache_errors<=0; copy_errors<=0;
            attention_errors<=0; completed_heads<=0; completed_copies<=0; cycles<=0;
            attn_q_addr<=0; attn_k_addr<=0; attn_v_addr<=0; attn_y_addr<=0;
            attn_tokens<=0; attn_position<=0;
        end else begin
            if(ack && state==IDLE) begin
                done<=0; errors<=0; cache_errors<=0; copy_errors<=0; attention_errors<=0;
            end
            if(busy) cycles<=cycles+1;
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; cache_errors<=0; copy_errors<=0; attention_errors<=0;
                    completed_heads<=0; completed_copies<=0; cycles<=0;
                    clearing<=cmd_clear; layer<=cmd_layer; position<=cmd_position; head<=0;
                    q_addr<=cmd_q_addr; k_addr<=cmd_k_addr; v_addr<=cmd_v_addr; y_addr<=cmd_y_addr;
                    if(cmd_clear) state<=CACHE_PREPARE;
                    else if(faulted) begin errors<=8; done<=1; end
                    else state<=CACHE_PREPARE;
                end
                CACHE_PREPARE: begin
                    if(!clearing && (!valid_buffers || layer>=N_LAYERS || position>=MAX_CONTEXT_LEN)) begin
                        errors<=1; state<=FINISH;
                    end else state<=CACHE_ISSUE;
                end
                CACHE_ISSUE: if(cache_ready) state<=CACHE_WAIT;
                CACHE_WAIT: if(cache_done) begin
                    cache_errors<=cache_result_errors; copy_errors<=cache_copy_errors;
                    completed_copies<=cache_completed_copies;
                    if(cache_result_errors!=0) begin errors<=2; state<=FINISH; end
                    else if(clearing) begin faulted<=0; state<=FINISH; end
                    else state<=LOOKUP_PREPARE;
                end
                LOOKUP_PREPARE: state<=LOOKUP_ISSUE;
                LOOKUP_ISSUE: if(cache_ready) state<=LOOKUP_WAIT;
                LOOKUP_WAIT: if(cache_done) begin
                    if(cache_result_errors!=0 || !lookup_valid) begin
                        cache_errors<=cache_result_errors;
                        errors<=2; faulted<=1; state<=FINISH;
                    end else begin
                        attn_q_addr<=q_addr+head*HEAD_BYTES;
                        attn_y_addr<=y_addr+head*HEAD_BYTES;
                        attn_k_addr<=lookup_k_addr; attn_v_addr<=lookup_v_addr;
                        attn_tokens<=lookup_tokens; attn_position<=position;
                        state<=ATTN_PREPARE;
                    end
                end
                ATTN_PREPARE: state<=ATTN_ISSUE;
                ATTN_ISSUE: if(attn_cmd_ready) state<=ATTN_WAIT;
                ATTN_WAIT: if(attn_done) begin
                    completed_heads<=completed_heads+GROUP_HEADS;
                    if(attn_result_errors!=0) begin
                        attention_errors<=attn_result_errors; errors<=4; faulted<=1; state<=FINISH;
                    end else if(head==N_HEADS-GROUP_HEADS) state<=FINISH;
                    else begin head<=head+GROUP_HEADS; state<=LOOKUP_PREPARE; end
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
