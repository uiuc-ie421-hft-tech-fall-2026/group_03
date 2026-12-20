`timescale 1ns / 1ps
// Contiguous row partitions. Split output on complete AXI beats so child
// padding cannot overwrite the peer. Validate the whole command before launch.
// Per-channel layout (CHANNEL_STRIDE!=0): a command whose weight address lies in
// [CHANNEL_BASE, CHANNEL_BASE+PORTS*CHANNEL_STRIDE) names channel 0's copy of
// the matrix, and lane i reads the same offset in channel i, where
// tools/pack_model.py --channels put exactly lane i's rows. Other addresses
// keep the contiguous split. CHANNEL_STRIDE=0 builds the contiguous split only.
module matvec_partition_controller #(parameter integer RADIX3=1, PORTS=2,
    parameter logic [39:0] CHANNEL_BASE=0, CHANNEL_STRIDE=0) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_activation_addr,cmd_weight_addr,cmd_result_addr,
    input logic [15:0] cmd_cols,cmd_rows,
    input logic cmd_int16,cmd_bf16_output,cmd_bf16_input,
    input logic signed [8:0] cmd_shift,
    input logic [15:0] cmd_weight_scale,
    input logic cmd_scale_from_ddr,
    input logic [39:0] cmd_scale_addr,
    input logic ack,
    output logic busy,done,
    output logic [8:0] errors,
    output logic [31:0] cycles,read_beats,write_beats,read_wait,compute_stalls,
    output logic [PORTS-1:0] child_cmd_valid,
    input logic [PORTS-1:0] child_cmd_ready,child_done,
    input logic [8:0] child_errors[PORTS],
    input logic [31:0] child_read_beats[PORTS],child_write_beats[PORTS],child_read_wait[PORTS],child_compute_stalls[PORTS],
    output logic [39:0] child_activation_addr,child_weight_addr[PORTS],child_result_addr[PORTS],child_scale_addr,
    output logic [15:0] child_cols,child_rows[PORTS],child_weight_scale,
    output logic child_int16,child_bf16_output,child_bf16_input,child_scale_from_ddr,
    output logic signed [8:0] child_shift
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    typedef enum logic [2:0] {IDLE,PREPARE,SPANS,ENDS,VALIDATE,DISPATCH,RUN,FINISH} state_t;
    state_t state;
    typedef struct packed {
        logic [39:0] activation_addr, weight_addr, result_addr, scale_addr;
        logic [15:0] cols, rows, weight_scale;
        logic int16, bf16_output, bf16_input, scale_from_ddr;
        logic signed [8:0] shift;
    } command_t;
    command_t command;

    logic [PORTS-1:0] enabled,pending,launched,finished;
    // The command contract admits only multiples of 64 columns.
    wire [12:0] radix3_groups=({1'b0,command.cols[15:6],2'b00}+13'd4)/13'd5;
    wire [31:0] stride_next=RADIX3 ? 32'(radix3_groups)<<4 : 32'(command.cols)>>2;
    logic [31:0] stride,weight_bytes,activation_bytes,result_bytes,partition_rows,partition_weight_bytes;
    logic valid_q;
    // The per-lane split is built over ENDS and VALIDATE, so DISPATCH only
    // adds the base addresses. Doing all of it in DISPATCH was the worst
    // routed path once the counter sums were registered.
    localparam bit CHANNELS=CHANNEL_STRIDE!=0;
    localparam integer LANE_W=CHANNELS ? 40 : 32;
    localparam logic [40:0] CHANNEL_END=41'(CHANNEL_BASE)+41'(PORTS)*41'(CHANNEL_STRIDE);
    localparam logic [40:0] LAST_CHANNEL=41'(PORTS-1)*41'(CHANNEL_STRIDE);
    logic channel;
    logic [31:0] lane_start[PORTS];
    logic [LANE_W-1:0] lane_weight[PORTS];
    logic [15:0] lane_rows[PORTS];
    logic [PORTS-1:0] lane_active;
    wire [31:0] activation_bytes_next=32'(command.cols)<<(command.int16 || command.bf16_input);
    wire [31:0] lanes=command.bf16_output ? 8 : 4;
    wire [31:0] output_beats=command.bf16_output ? (32'(command.rows)+7)>>3 : (32'(command.rows)+3)>>2;
    wire [31:0] partition_rows_next=PORTS==2 ?
        (32'(command.rows)>lanes ? ((32'(command.rows)>>1)+lanes-1)&~(lanes-1) : 32'(command.rows)) :
        ((output_beats+PORTS-1)/PORTS)*lanes;
    // The counters are statistics, so they are summed through a registered
    // tree: one register per lane, then sums of four lanes, then the total.
    // Adding every lane in one cycle was the worst routed path at 16 lanes.
    // FINISH waits for the tree to drain, so the totals are exact when done rises.
    localparam integer GROUPS=(PORTS+3)/4;
    logic [31:0] lane_reads[PORTS],lane_writes[PORTS],lane_wait[PORTS],lane_stalls[PORTS];
    logic [31:0] group_reads[GROUPS],group_writes[GROUPS],group_wait[GROUPS],group_stalls[GROUPS];
    logic [31:0] group_reads_next[GROUPS],group_writes_next[GROUPS],group_wait_next[GROUPS],group_stalls_next[GROUPS];
    logic [31:0] sum_reads,sum_writes,sum_wait,sum_stalls;
    logic [1:0] drain;
    logic [8:0] child_error_union;
    always_comb begin
        sum_reads=0;sum_writes=0;sum_wait=0;sum_stalls=0;child_error_union=0;
        for(integer g=0;g<GROUPS;g++) begin
            group_reads_next[g]=0;group_writes_next[g]=0;group_wait_next[g]=0;group_stalls_next[g]=0;
            sum_reads+=group_reads[g];sum_writes+=group_writes[g];
            sum_wait+=group_wait[g];sum_stalls+=group_stalls[g];
        end
        for(integer i=0;i<PORTS;i++) begin
            group_reads_next[i/4]+=lane_reads[i];group_writes_next[i/4]+=lane_writes[i];
            group_wait_next[i/4]+=lane_wait[i];group_stalls_next[i/4]+=lane_stalls[i];
            if(launched[i] && child_done[i]) child_error_union|=child_errors[i];
        end
    end
    always_ff @(posedge clk) begin
        if(!resetn || (cmd_valid && cmd_ready)) begin
            for(integer i=0;i<PORTS;i++) begin lane_reads[i]<=0;lane_writes[i]<=0;lane_wait[i]<=0;lane_stalls[i]<=0;end
            for(integer g=0;g<GROUPS;g++) begin group_reads[g]<=0;group_writes[g]<=0;group_wait[g]<=0;group_stalls[g]<=0;end
        end else if(busy) begin
            for(integer i=0;i<PORTS;i++) begin
                lane_reads[i]<=launched[i] ? child_read_beats[i] : 32'd0;
                lane_writes[i]<=launched[i] ? child_write_beats[i] : 32'd0;
                lane_wait[i]<=launched[i] ? child_read_wait[i] : 32'd0;
                lane_stalls[i]<=launched[i] ? child_compute_stalls[i] : 32'd0;
            end
            for(integer g=0;g<GROUPS;g++) begin
                group_reads[g]<=group_reads_next[g];group_writes[g]<=group_writes_next[g];
                group_wait[g]<=group_wait_next[g];group_stalls[g]<=group_stalls_next[g];
            end
        end
    end
    initial if(PORTS<1 || PORTS>32) $fatal(1,"PORTS must be 1 to 32");
    wire [31:0] result_bytes_next=output_beats<<4;
    logic [40:0] ae,we,re,se;
    // Lane 0's slice must end inside channel 0; the others sit at the same offset.
    logic channel_fit;
    wire valid_command=command.cols!=0 && command.cols<=FFN_DIM && command.cols[5:0]==0 && command.rows!=0 && command.rows<=FFN_DIM &&
        command.activation_addr[3:0]==0 && command.weight_addr[3:0]==0 && command.result_addr[3:0]==0 &&
        {1'b0,command.activation_addr}>=DDR_BASE && ae<=DDR_LIMIT &&
        {1'b0,command.weight_addr}>=DDR_BASE && we<=DDR_LIMIT &&
        {1'b0,command.result_addr}>=DDR_BASE && re<=DDR_LIMIT &&
        (re<={1'b0,command.activation_addr} || {1'b0,command.result_addr}>=ae) &&
        (channel ? command.bf16_output && channel_fit && (re<=41'(CHANNEL_BASE) || {1'b0,command.result_addr}>=CHANNEL_END) :
                   (re<={1'b0,command.weight_addr} || {1'b0,command.result_addr}>=we)) &&
        (!command.scale_from_ddr || (command.bf16_output && command.scale_addr[3:0]==0 &&
          {1'b0,command.scale_addr}>=DDR_BASE && se<=DDR_BASE+MODEL_BYTES &&
          (re<={1'b0,command.scale_addr} || {1'b0,command.result_addr}>=se)));
    assign cmd_ready=resetn && !busy;
    assign child_cmd_valid=resetn && state==RUN ? pending : '0;
    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE;busy<=0;done<=0;errors<=0;cycles<=0;read_beats<=0;write_beats<=0;read_wait<=0;compute_stalls<=0;
            enabled<=0;pending<=0;launched<=0;finished<=0;command<='0;channel<=0;
            child_activation_addr<=0;child_scale_addr<=0;child_cols<=0;child_weight_scale<=0;
            child_int16<=0;child_bf16_output<=0;child_bf16_input<=0;child_scale_from_ddr<=0;child_shift<=0;
            for(integer i=0;i<PORTS;i++) begin child_weight_addr[i]<=0;child_result_addr[i]<=0;child_rows[i]<=0;end
        end else if(cmd_valid && cmd_ready) begin
            done<=0;errors<=0;cycles<=0;read_beats<=0;write_beats<=0;read_wait<=0;compute_stalls<=0;
            // Capture the descriptor before stride/span validation; the layer
            // controller's command mux must not feed the entire validation path.
            state<=PREPARE;busy<=1;pending<=0;launched<=0;finished<=0;
            command.activation_addr<=cmd_activation_addr;
            command.weight_addr<=cmd_weight_addr;
            command.result_addr<=cmd_result_addr;
            command.cols<=cmd_cols;
            command.rows<=cmd_rows;
            command.int16<=cmd_int16;
            command.bf16_output<=cmd_bf16_output;
            command.bf16_input<=cmd_bf16_input;
            command.shift<=cmd_shift;
            command.weight_scale<=cmd_weight_scale;
            command.scale_from_ddr<=cmd_scale_from_ddr;
            command.scale_addr<=cmd_scale_addr;
        end else if(busy) begin
            cycles<=cycles+1;
            read_beats<=sum_reads;write_beats<=sum_writes;
            read_wait<=sum_wait;compute_stalls<=sum_stalls;
            if(state==PREPARE) begin
                channel<=CHANNELS && {1'b0,command.weight_addr}>=41'(CHANNEL_BASE) && {1'b0,command.weight_addr}<CHANNEL_END;
                stride<=stride_next; activation_bytes<=activation_bytes_next;
                result_bytes<=result_bytes_next; partition_rows<=partition_rows_next;
                state<=SPANS;
            end else if(state==SPANS) begin
                weight_bytes<=stride*32'(command.rows);
                partition_weight_bytes<=partition_rows*stride;
                state<=ENDS;
            end else if(state==ENDS) begin
                ae<={1'b0,command.activation_addr}+41'(activation_bytes);
                // In channel mode the furthest byte read is the last lane's slice.
                we<=channel ? {1'b0,command.weight_addr}+LAST_CHANNEL+41'(partition_weight_bytes) :
                              {1'b0,command.weight_addr}+41'(weight_bytes);
                channel_fit<={1'b0,command.weight_addr}-41'(CHANNEL_BASE)+41'(partition_weight_bytes)<=41'(CHANNEL_STRIDE);
                re<={1'b0,command.result_addr}+41'(result_bytes);
                se<={1'b0,command.scale_addr}+41'd16;
                for(integer i=0;i<PORTS;i++) begin
                    lane_start[i]<=i*partition_rows;
                    lane_weight[i]<=channel ? LANE_W'(41'(i)*41'(CHANNEL_STRIDE)) : LANE_W'(i*partition_weight_bytes);
                end
                state<=VALIDATE;
            end else if(state==VALIDATE) begin
                valid_q<=valid_command;
                for(integer i=0;i<PORTS;i++) begin
                    lane_active[i]<=lane_start[i]<command.rows;
                    lane_rows[i]<=lane_start[i]>=command.rows ? 16'd0 :
                        16'(i==PORTS-1 || (command.rows-lane_start[i])<partition_rows ? command.rows-lane_start[i] : partition_rows);
                end
                state<=DISPATCH;
            end else if(state==DISPATCH) begin
                launched<=0;finished<=0;
                for(integer i=0;i<PORTS;i++) begin
                    enabled[i]<=lane_active[i];
                    pending[i]<=lane_active[i];
                    child_weight_addr[i]<=command.weight_addr+40'(lane_weight[i]);
                    child_result_addr[i]<=command.result_addr+40'(lane_start[i]<<(command.bf16_output ? 1 : 2));
                    child_rows[i]<=lane_rows[i];
                end
                child_activation_addr<=command.activation_addr;child_scale_addr<=command.scale_addr;child_cols<=command.cols;
                child_weight_scale<=command.weight_scale;child_int16<=command.int16;child_bf16_output<=command.bf16_output;
                child_bf16_input<=command.bf16_input;child_scale_from_ddr<=command.scale_from_ddr;child_shift<=command.shift;
                if(valid_q) begin state<=RUN;busy<=1;end
                else begin pending<=0;busy<=0;done<=1;errors<=1;state<=IDLE;end
            end else if(state==RUN) begin
                for(integer i=0;i<PORTS;i++) begin
                    if(pending[i] && child_cmd_ready[i]) begin pending[i]<=0;launched[i]<=1;end
                    if(launched[i] && child_done[i]) finished[i]<=1;
                end
                errors<=errors | child_error_union;
                if((finished & enabled)==enabled) begin state<=FINISH;drain<=0;end
            end else if(state==FINISH) begin
                // Lane stage, group stage, then the totals land with done.
                if(drain==2) begin busy<=0;done<=1;state<=IDLE;end
                else drain<=drain+2'd1;
            end
        end else if(ack) done<=0;
    end
endmodule
