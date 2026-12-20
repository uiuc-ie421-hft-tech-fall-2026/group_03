`timescale 1ns / 1ps
// Split contiguous vocabulary rows over two or more independent LM-head DMA engines.
// Capture boundaries are whole 128-bit beats. In-place capture uses one child
// so neither child can overwrite hidden input before its peer has cached it.
module lm_head_partition_controller #(parameter integer PORTS=2) (
    input logic clk, resetn, cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_hidden_addr, cmd_logits_addr,
    input logic [31:0] cmd_first_row, cmd_rows,
    input logic cmd_capture, ack,
    output logic busy, done,
    output logic [3:0] errors,
    output logic [2:0] engine_errors,
    output logic [31:0] selected_token, completed_rows, cycles, read_beats, write_beats,
    output logic [15:0] selected_logit,
    output logic [PORTS-1:0] child_cmd_valid,
    input logic [PORTS-1:0] child_cmd_ready, child_done,
    output logic [39:0] child_hidden_addr, child_logits_addr [PORTS],
    output logic [31:0] child_first_row [PORTS], child_rows [PORTS],
    output logic child_capture,
    input logic [3:0] child_errors [PORTS],
    input logic [2:0] child_engine_errors [PORTS],
    input logic [31:0] child_token [PORTS], child_completed_rows [PORTS],
                       child_read_beats [PORTS], child_write_beats [PORTS],
    input logic [15:0] child_logit [PORTS]
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::VOCAB_SIZE;
    // REDUCE replaces the old FINISH_PAIR. It is a one-lane-per-cycle scan, so
    // the state count is unchanged and the enum still fits in three bits.
    typedef enum logic [2:0] {IDLE,DESC_PREP,DESC_VALIDATE,PREPARE,PARTITION,RUN,REDUCE,FINISH} state_t;
    state_t state;
    logic [PORTS-1:0] enabled, pending, launched, finished;
    logic [31:0] tokens [PORTS], counts [PORTS];
    logic [15:0] logits [PORTS];
    localparam integer ROW_W=$clog2(VOCAB_SIZE+1);
    // Width of the row-split remainder, which ranges 0..PORTS-1. This was a
    // fixed three bits, which truncated above eight ports and piled the extra
    // rows onto the last lane.
    localparam integer REM_W=$clog2(PORTS);
    // Width of the reduction scan index, which walks 0..PORTS-1.
    localparam integer SCAN_W=$clog2(PORTS);
    logic [31:0] saved_rows_full,saved_first_row_full;
    logic [ROW_W-1:0] saved_rows,saved_first_row,split_chunk,split_quotient;
    logic [REM_W-1:0] split_remainder;
    logic saved_split;
    logic [39:0] saved_logits_addr,saved_hidden_addr;
    logic [32:0] row_end;
    logic [40:0] hidden_end,logits_end;
    wire [33:0] capture_bytes=(({2'b0,saved_rows_full}+34'd7)>>3)<<4;
    wire descriptor_ok=saved_rows_full!=0 && saved_first_row_full<VOCAB_SIZE && row_end<=VOCAB_SIZE &&
        saved_hidden_addr[3:0]==0 && {1'b0,saved_hidden_addr}>=SCRATCH_BASE &&
        hidden_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        (!child_capture || (saved_logits_addr[3:0]==0 && {1'b0,saved_logits_addr}>=SCRATCH_BASE &&
                          logits_end<=SCRATCH_BASE+SCRATCH_BYTES));
    wire overlap=child_capture && {1'b0,saved_logits_addr}<hidden_end &&
                                {1'b0,saved_hidden_addr}<logits_end;
    logic [ROW_W-1:0] offsets[PORTS], partitions[PORTS];
    // PARTITION takes two cycles: the split is registered here first, then the
    // child descriptors are built from the registered copy.
    logic [ROW_W-1:0] offsets_q[PORTS], partitions_q[PORTS];
    logic partition_ready;
    logic [ROW_W-1:0] quota;
    logic [PORTS-1:0] active;
    // The beat counters are statistics, so they are summed through a
    // registered tree: one register per lane, then sums of four lanes, then
    // the total. Adding every lane in one cycle was the worst routed path at
    // 16 ports. FINISH waits for the tree to drain, so the totals are exact
    // when done rises.
    localparam integer GROUPS=(PORTS+3)/4;
    logic [31:0] lane_reads[PORTS],lane_writes[PORTS];
    logic [31:0] group_reads[GROUPS],group_writes[GROUPS],group_reads_next[GROUPS],group_writes_next[GROUPS];
    logic [1:0] drain;
    logic [31:0] sum_reads,sum_writes,sum_counts;
    // Running champion for the REDUCE scan, replacing the fixed four-input
    // winner array and the two-stage pair tree.
    logic [31:0] best_token;
    logic [15:0] best_logit;
    logic best_valid;
    logic [SCAN_W-1:0] scan_index;
    logic [3:0] new_errors;
    logic [2:0] new_engine_errors;
    initial if(PORTS<2 || PORTS>32) $fatal(1,"LM head needs two to thirty-two ports");
    always_comb begin
        quota=0;
        for(integer i=0;i<PORTS;i++) begin
            if(PORTS==2) begin
                // Preserve the accepted two-port split exactly.
                offsets[i]=ROW_W'(i)*split_chunk;
                partitions[i]=0;
                if(offsets[i]<saved_rows)
                    partitions[i]=(i==PORTS-1 || saved_rows-offsets[i]<split_chunk) ?
                        saved_rows-offsets[i] : split_chunk;
            end else begin
                // Lane j<PORTS-1 takes 8*(quotient+(j<remainder)) rows, so the
                // rows before lane i sum to 8*(i*quotient+min(i,remainder)).
                // Computing that closed form per lane replaces a running sum
                // whose carry chain grew by one adder per port.
                quota=(split_quotient+ROW_W'(REM_W'(i)<split_remainder))<<3;
                if(!saved_split) begin
                    // Lane 0 takes everything. Later lanes keep the offset the
                    // running sum gave them (saved_rows), with no rows.
                    offsets[i]=i==0 ? 0 : saved_rows;
                    partitions[i]=i==0 ? saved_rows : 0;
                end else begin
                    offsets[i]=(ROW_W'(i)*split_quotient+
                                (ROW_W'(i)<ROW_W'(split_remainder) ? ROW_W'(i) : ROW_W'(split_remainder)))<<3;
                    // offsets[PORTS-1]=8*((rows>>3)-quotient) <= rows, so the
                    // last lane's 8*quotient+rows%8 can't underflow.
                    partitions[i]=i==PORTS-1 ? saved_rows-offsets[i] : quota;
                end
            end
            active[i]=partitions_q[i]!=0;
        end
        sum_reads=0;sum_writes=0;sum_counts=0;new_errors=0;new_engine_errors=0;
        for(integer g=0;g<GROUPS;g++) begin
            group_reads_next[g]=0;group_writes_next[g]=0;
            sum_reads+=group_reads[g];sum_writes+=group_writes[g];
        end
        for(integer i=0;i<PORTS;i++) begin
            group_reads_next[i/4]+=lane_reads[i];group_writes_next[i/4]+=lane_writes[i];
            if(launched[i] && child_done[i]) begin
                new_errors|=child_errors[i];new_engine_errors|=child_engine_errors[i];
            end
            sum_counts+=counts[i];
        end
    end
    always_ff @(posedge clk) begin
        if(!resetn || (cmd_valid && cmd_ready)) begin
            for(integer i=0;i<PORTS;i++) begin lane_reads[i]<=0;lane_writes[i]<=0;end
            for(integer g=0;g<GROUPS;g++) begin group_reads[g]<=0;group_writes[g]<=0;end
        end else if(busy) begin
            for(integer i=0;i<PORTS;i++) begin
                lane_reads[i]<=launched[i] ? child_read_beats[i] : 32'd0;
                lane_writes[i]<=launched[i] ? child_write_beats[i] : 32'd0;
            end
            for(integer g=0;g<GROUPS;g++) begin
                group_reads[g]<=group_reads_next[g];group_writes[g]<=group_writes_next[g];
            end
        end
    end
    function automatic logic greater(input logic [15:0] a,b);
        if (a[14:0]==0 && b[14:0]==0) greater=0;
        else if (a[15]!=b[15]) greater=!a[15];
        else greater=a[15] ? a[14:0]<b[14:0] : a[14:0]>b[14:0];
    endfunction
    assign cmd_ready=resetn && !busy;
    assign child_cmd_valid=resetn && state==RUN ? pending : '0;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; engine_errors<=0;
            selected_token<=32'hffffffff; selected_logit<=0; completed_rows<=0;
            cycles<=0; read_beats<=0; write_beats<=0;
            enabled<=0; pending<=0; launched<=0; finished<=0;
            best_valid<=0; best_token<=32'hffffffff; best_logit<=0; scan_index<=0;
            saved_rows_full<=0; saved_first_row_full<=0;
            saved_rows<=0; saved_first_row<=0; split_chunk<=0; split_quotient<=0;
            split_remainder<=0; saved_split<=0; saved_logits_addr<=0; saved_hidden_addr<=0;
            partition_ready<=0;
            row_end<=0; hidden_end<=0; logits_end<=0;
            child_hidden_addr<=0; child_capture<=0;
            for (int i=0;i<PORTS;i++) begin
                child_logits_addr[i]<=0; child_first_row[i]<=0; child_rows[i]<=0;
                tokens[i]<=32'hffffffff; counts[i]<=0; logits[i]<=0;
            end
        end else if (cmd_valid && cmd_ready) begin
            done<=0; errors<=0; engine_errors<=0;
            selected_token<=32'hffffffff; selected_logit<=0; completed_rows<=0;
            cycles<=0; read_beats<=0; write_beats<=0;
            enabled<=0;pending<=0; launched<=0; finished<=0;
            best_valid<=0; best_token<=32'hffffffff; best_logit<=0; scan_index<=0;
            saved_hidden_addr<=cmd_hidden_addr; child_capture<=cmd_capture;
            partition_ready<=0;
            saved_logits_addr<=cmd_logits_addr;
            saved_rows_full<=cmd_rows; saved_first_row_full<=cmd_first_row;
            for (int i=0;i<PORTS;i++) begin tokens[i]<=32'hffffffff; counts[i]<=0; logits[i]<=0; end
            state<=DESC_PREP; busy<=1;
        end else if (busy) begin
            cycles<=cycles+1;
            read_beats<=sum_reads;write_beats<=sum_writes;
            if (state==DESC_PREP) begin
                row_end<={1'b0,saved_first_row_full}+{1'b0,saved_rows_full};
                hidden_end<={1'b0,saved_hidden_addr}+41'd5120;
                logits_end<={1'b0,saved_logits_addr}+{7'd0,capture_bytes};
                state<=DESC_VALIDATE;
            end else if (state==DESC_VALIDATE) begin
                if (descriptor_ok) begin
                    // Narrow only after validating all original descriptor bits.
                    saved_rows<=ROW_W'(saved_rows_full);
                    saved_first_row<=ROW_W'(saved_first_row_full);
                    saved_split<=saved_rows_full>8 && !overlap;
                    state<=PREPARE;
                end else begin
                    done<=1; errors<=1; busy<=0; state<=IDLE;
                end
            end else if (state==PREPARE) begin
                split_chunk<=saved_split ? ((saved_rows/ROW_W'(PORTS))+ROW_W'(7)) & ~ROW_W'(7) : saved_rows;
                split_quotient<=(saved_rows>>3)/ROW_W'(PORTS);
                split_remainder<=REM_W'((saved_rows>>3)%ROW_W'(PORTS));
                state<=PARTITION;
            end else if (state==PARTITION) begin
                if (!partition_ready) begin
                    for(integer i=0;i<PORTS;i++) begin
                        offsets_q[i]<=offsets[i]; partitions_q[i]<=partitions[i];
                    end
                    partition_ready<=1;
                end else begin
                    enabled<=active; pending<=active;
                    // The lanes are the only readers of this copy, so it can be
                    // placed among them, away from the validation logic.
                    child_hidden_addr<=saved_hidden_addr;
                    for(integer i=0;i<PORTS;i++) begin
                        child_logits_addr[i]<=saved_logits_addr+(40'(offsets_q[i])<<1);
                        child_first_row[i]<=32'(saved_first_row)+32'(offsets_q[i]);
                        child_rows[i]<=32'(partitions_q[i]);
                    end
                    state<=RUN;
                end
            end else if (state==RUN) begin
                for (int i=0;i<PORTS;i++) begin
                    if (pending[i] && child_cmd_ready[i]) begin pending[i]<=0; launched[i]<=1; end
                    if (launched[i] && child_done[i]) begin
                        finished[i]<=1; tokens[i]<=child_token[i];
                        logits[i]<=child_logit[i]; counts[i]<=child_completed_rows[i];
                    end
                end
                errors<=errors | new_errors;
                engine_errors<=engine_errors | new_engine_errors;
                if ((finished & enabled)==enabled) begin
                    scan_index<=0; best_valid<=0;
                    best_token<=32'hffffffff; best_logit<=0;
                    state<=REDUCE;
                end
            end else if (state==REDUCE) begin
                // One lane per cycle, lowest index first. Partitions are handed
                // out in ascending row order, so lane order is row order. A later
                // lane replaces the running best only on a STRICTLY greater
                // logit, so an exact tie keeps the earlier token. That is the
                // same rule the pair tree enforced with !greater(right,left),
                // and it is what makes the result the earliest global index
                // among the maxima. Disabled lanes are skipped, so a gap in the
                // enabled set (lane 3 active while lane 2 is not) is harmless.
                if (enabled[scan_index] &&
                    (!best_valid || greater(logits[scan_index],best_logit))) begin
                    best_token<=tokens[scan_index];
                    best_logit<=logits[scan_index];
                    best_valid<=1;
                end
                if (scan_index==SCAN_W'(PORTS-1)) begin state<=FINISH; drain<=0; end
                else scan_index<=scan_index+SCAN_W'(1);
            end else if (state==FINISH) begin
                completed_rows<=sum_counts;
                // best_valid is false only when no lane was enabled, which the
                // descriptor check already rejects. Guarding anyway leaves
                // selected_token at its per-command 32'hffffffff, as before.
                if (errors==0 && best_valid) begin
                    selected_token<=best_token;selected_logit<=best_logit;
                end
                // Lane stage, group stage, then the beat totals land with done.
                if (drain==2) begin busy<=0; done<=1; state<=IDLE; end
                else drain<=drain+2'd1;
            end
        end else if (ack) done<=0;
    end
endmodule
