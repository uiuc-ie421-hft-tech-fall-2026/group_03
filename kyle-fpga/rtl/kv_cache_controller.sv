`timescale 1ns / 1ps
// Owns cache validity and emits copy descriptors to the shared vector engine.
// The parent must grant exclusive use of that engine for the whole command.
// Global reset must also reset/drain the copy engine; clear is an idle command.
module kv_cache_controller (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [1:0] cmd_op, // 0 append all K/V heads, 1 lookup Q head, 2 clear all
    input logic [5:0] cmd_layer,cmd_q_head,
    input logic [12:0] cmd_position,
    input logic [39:0] cmd_k_addr,cmd_v_addr,
    input logic ack,
    output logic busy,done,
    output logic [2:0] errors, // descriptor, invalid prefix/order, copy failure
    output logic [6:0] copy_errors,
    output logic [3:0] completed_copies,
    output logic [31:0] cycles,
    output logic lookup_valid,
    output logic [39:0] lookup_k_addr,lookup_v_addr,
    output logic [12:0] lookup_tokens,
    output logic copy_cmd_valid,
    input logic copy_cmd_ready,
    output logic [39:0] copy_src_addr,copy_dst_addr,
    output logic [15:0] copy_length, // BF16 elements; connect to vector op COPY
    output logic copy_ack,
    input logic copy_done,
    input logic [6:0] copy_result_errors
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    localparam integer HEAD_BYTES=HEAD_DIM*2;
    localparam integer TOKEN_BYTES=N_KV_HEADS*HEAD_BYTES;
    localparam integer HEAD_STRIDE=MAX_CONTEXT_LEN*HEAD_BYTES;
    localparam integer VALUE_STRIDE=N_KV_HEADS*HEAD_STRIDE;
    localparam integer LAYER_STRIDE=2*VALUE_STRIDE;
    localparam integer Q_PER_KV=N_HEADS/N_KV_HEADS;
    localparam logic [40:0] CACHE_BASE=DDR_BASE+KV_OFFSET;
    localparam logic [40:0] CACHE_LIMIT=CACHE_BASE+KV_BYTES;
    initial if(N_LAYERS!=30 || N_KV_HEADS!=5 || HEAD_DIM!=128 || MAX_CONTEXT_LEN!=4096)
        $fatal(1,"Update KV slot address mapping for changed model dimensions");

    typedef enum logic [2:0] {IDLE,PREPARE,ISSUE,WAIT_COPY,FINISH} state_t;
    state_t state;
    logic [12:0] valid_tokens[0:N_LAYERS-1];
    logic [5:0] layer;
    logic [12:0] position;
    logic [39:0] k_addr,v_addr;
    logic [2:0] head;
    logic is_value;

    function automatic logic source_valid(input logic [39:0] address);
        logic [40:0] first,last;
        begin
            first={1'b0,address}; last=first+TOKEN_BYTES;
            // Keep source vectors disjoint from the complete cache: subsequent
            // head copies must not read data overwritten by an earlier copy.
            source_valid=address[3:0]==0 && first>=DDR_BASE && last<=DDR_LIMIT &&
                         (last<=CACHE_BASE || first>=CACHE_LIMIT);
        end
    endfunction
    function automatic logic [39:0] head_address(
        input logic [5:0] l,input logic value,input logic [5:0] h,input logic [12:0] p);
        logic [8:0] layer_slots,slot;
        begin
            // Valid descriptors bound l<30, h<5, p<4096. One slot is a
            // 4096*256-byte head; compute its 0..299 index before the wide
            // cache-base addition. The base itself is not slot aligned.
            layer_slots=({3'd0,l}<<3)+({3'd0,l}<<1);
            slot=layer_slots+(value ? 9'd5 : 9'd0)+{3'd0,h};
            head_address=CACHE_BASE+{12'd0,slot,p[11:0],8'd0};
        end
    endfunction

    assign cmd_ready=state==IDLE;
    assign busy=state!=IDLE;
    assign copy_cmd_valid=state==ISSUE;
    assign copy_ack=state==PREPARE || state==FINISH;
    assign copy_length=HEAD_DIM;

    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; done<=0; errors<=0; copy_errors<=0;
            completed_copies<=0; cycles<=0; lookup_valid<=0;
            lookup_k_addr<=0; lookup_v_addr<=0; lookup_tokens<=0;
            layer<=0; position<=0; k_addr<=0; v_addr<=0; head<=0; is_value<=0;
            copy_src_addr<=0; copy_dst_addr<=0;
            for(integer i=0;i<N_LAYERS;i++) valid_tokens[i]<=0;
        end else begin
            if(ack && state==IDLE) begin done<=0; errors<=0; copy_errors<=0; lookup_valid<=0; end
            if(busy) cycles<=cycles+1;
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; copy_errors<=0; completed_copies<=0; cycles<=0;
                    lookup_valid<=0; lookup_k_addr<=0; lookup_v_addr<=0; lookup_tokens<=0;
                    if(cmd_op==2) begin
                        for(integer i=0;i<N_LAYERS;i++) valid_tokens[i]<=0;
                        done<=1;
                    end else if(cmd_op==3 || cmd_layer>=N_LAYERS || cmd_position>=MAX_CONTEXT_LEN) begin
                        errors<=1; done<=1;
                    end else if(cmd_op==1) begin
                        if(cmd_q_head>=N_HEADS) errors<=1;
                        else if(cmd_position>=valid_tokens[cmd_layer]) errors<=2;
                        else begin
                            lookup_k_addr<=head_address(cmd_layer,0,cmd_q_head/Q_PER_KV,13'd0);
                            lookup_v_addr<=head_address(cmd_layer,1,cmd_q_head/Q_PER_KV,13'd0);
                            lookup_tokens<=cmd_position+1;
                            lookup_valid<=1;
                        end
                        done<=1;
                    end else if(!source_valid(cmd_k_addr) || !source_valid(cmd_v_addr)) begin
                        errors<=1; done<=1;
                    end else if(cmd_position!=valid_tokens[cmd_layer]) begin
                        errors<=2; done<=1;
                    end else begin
                        layer<=cmd_layer; position<=cmd_position;
                        k_addr<=cmd_k_addr; v_addr<=cmd_v_addr;
                        head<=0; is_value<=0; state<=PREPARE;
                    end
                end
                PREPARE: begin
                    copy_src_addr<=(is_value ? v_addr : k_addr)+head*HEAD_BYTES;
                    copy_dst_addr<=head_address(layer,is_value,{3'b0,head},position);
                    state<=ISSUE;
                end
                ISSUE: if(copy_cmd_ready) state<=WAIT_COPY;
                WAIT_COPY: if(copy_done) begin
                    completed_copies<=completed_copies+1;
                    if(copy_result_errors!=0) begin
                        errors<=4; copy_errors<=copy_result_errors; state<=FINISH;
                    end else if(is_value && head==N_KV_HEADS-1) begin
                        // Commit only after every copy has drained its DDR write
                        // response. Failed appends leave this length unchanged.
                        valid_tokens[layer]<=position+1;
                        state<=FINISH;
                    end else begin
                        if(head==N_KV_HEADS-1) begin head<=0; is_value<=1; end
                        else head<=head+1;
                        state<=PREPARE;
                    end
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
