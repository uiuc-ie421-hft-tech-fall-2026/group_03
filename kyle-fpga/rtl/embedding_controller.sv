`timescale 1ns / 1ps
// Fetch one resident BF16 embedding using the shared vector COPY engine.
// Parent grants exclusive engine ownership until busy falls. Reset must also
// reset/drain the engine and its AXI peers. A failed copy leaves Y undefined.
module embedding_controller (
    input logic clk,resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [31:0] cmd_token,
    input logic [39:0] cmd_y_addr,
    input logic ack,
    output logic busy,done,
    output logic [1:0] errors, // bit 0 invalid descriptor, bit 1 copy failure
    output logic [6:0] copy_errors,
    output logic [31:0] cycles,
    output logic copy_cmd_valid,
    input logic copy_cmd_ready,
    output logic [39:0] copy_src_addr,copy_dst_addr,
    output logic [15:0] copy_length,
    output logic copy_ack,
    input logic copy_done,
    input logic [6:0] copy_result_errors
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    import bitnet_layer_pkg::*;
    localparam integer ROW_BYTES=2*HIDDEN_DIM;
    typedef enum logic [2:0] {IDLE,PREPARE,ISSUE,WAIT_COPY,FINISH} state_t;
    state_t state;
    wire [40:0] y_end={1'b0,cmd_y_addr}+ROW_BYTES;
    wire valid_descriptor=cmd_token<VOCAB_SIZE && cmd_y_addr[3:0]==0 &&
                          {1'b0,cmd_y_addr}>=SCRATCH_BASE &&
                          y_end<=SCRATCH_BASE+SCRATCH_BYTES;
    assign cmd_ready=resetn && state==IDLE;
    assign busy=state!=IDLE;
    assign copy_cmd_valid=state==ISSUE;
    assign copy_ack=state==PREPARE || state==FINISH;
    assign copy_length=HIDDEN_DIM;

    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; done<=0; errors<=0; copy_errors<=0; cycles<=0;
            copy_src_addr<=0; copy_dst_addr<=0;
        end else begin
            if(ack && state==IDLE) begin done<=0; errors<=0; copy_errors<=0; end
            if(busy) cycles<=cycles+1;
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; copy_errors<=0; cycles<=0;
                    if(!valid_descriptor) begin done<=1; errors<=1; end
                    else begin
                        copy_src_addr<=DDR_BASE+EMBEDDING_OFFSET+{9'd0,cmd_token}*ROW_BYTES;
                        copy_dst_addr<=cmd_y_addr;
                        state<=PREPARE;
                    end
                end
                PREPARE: state<=ISSUE;
                ISSUE: if(copy_cmd_ready) state<=WAIT_COPY;
                WAIT_COPY: if(copy_done) begin
                    copy_errors<=copy_result_errors;
                    if(copy_result_errors!=0) errors<=2;
                    state<=FINISH;
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
