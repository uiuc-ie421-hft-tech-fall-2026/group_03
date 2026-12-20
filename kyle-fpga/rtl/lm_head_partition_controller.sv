`timescale 1ns / 1ps
// Split contiguous vocabulary rows over two to four independent LM-head DMA engines.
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
    typedef enum logic [2:0] {IDLE,DESC_PREP,DESC_VALIDATE,PREPARE,PARTITION,RUN,FINISH_PAIR,FINISH} state_t;
    state_t state;
    logic [PORTS-1:0] enabled, pending, launched, finished;
    logic [31:0] tokens [PORTS], counts [PORTS];
    logic [15:0] logits [PORTS];
    localparam integer ROW_W=$clog2(VOCAB_SIZE+1);
    logic [31:0] saved_rows_full,saved_first_row_full;
    logic [ROW_W-1:0] saved_rows,saved_first_row,split_chunk,split_quotient;
    logic [2:0] split_remainder;
    logic saved_split;
    logic [39:0] saved_logits_addr;
    logic [32:0] row_end;
    logic [40:0] hidden_end,logits_end;
    wire [33:0] capture_bytes=(({2'b0,saved_rows_full}+34'd7)>>3)<<4;
    wire descriptor_ok=saved_rows_full!=0 && saved_first_row_full<VOCAB_SIZE && row_end<=VOCAB_SIZE &&
        child_hidden_addr[3:0]==0 && {1'b0,child_hidden_addr}>=SCRATCH_BASE &&
        hidden_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        (!child_capture || (saved_logits_addr[3:0]==0 && {1'b0,saved_logits_addr}>=SCRATCH_BASE &&
                          logits_end<=SCRATCH_BASE+SCRATCH_BYTES));
    wire overlap=child_capture && {1'b0,saved_logits_addr}<hidden_end &&
                                {1'b0,child_hidden_addr}<logits_end;
    logic [ROW_W-1:0] offsets[PORTS], partitions[PORTS];
    logic [ROW_W-1:0] partition_cursor,quota;
    logic [PORTS-1:0] active;
    logic [31:0] sum_reads,sum_writes,sum_counts;
    logic [3:0] winner_enabled;
    logic [31:0] winner_tokens [0:3],pair_token [0:1];
    logic [15:0] winner_logits [0:3],pair_logit [0:1];
    logic [1:0] pair_valid;
    logic [3:0] new_errors;
    logic [2:0] new_engine_errors;
    initial if(PORTS<2 || PORTS>4) $fatal(1,"LM head needs two to four ports");
    always_comb begin
        partition_cursor=0;quota=0;
        for(integer i=0;i<PORTS;i++) begin
            if(PORTS==2) begin
                // Preserve the accepted two-port split exactly.
                offsets[i]=ROW_W'(i)*split_chunk;
                partitions[i]=0;
                if(offsets[i]<saved_rows)
                    partitions[i]=(i==PORTS-1 || saved_rows-offsets[i]<split_chunk) ?
                        saved_rows-offsets[i] : split_chunk;
            end else begin
                offsets[i]=partition_cursor;
                quota=(split_quotient+ROW_W'(i<split_remainder))<<3;
                if(!saved_split) partitions[i]=i==0 ? saved_rows : 0;
                else partitions[i]=i==PORTS-1 ? saved_rows-partition_cursor : quota;
                partition_cursor+=partitions[i];
            end
            active[i]=partitions[i]!=0;
        end
        sum_reads=0;sum_writes=0;sum_counts=0;new_errors=0;new_engine_errors=0;
        for(integer i=0;i<4;i++) begin
            winner_enabled[i]=0;winner_tokens[i]=32'hffffffff;winner_logits[i]=0;
        end
        for(integer i=0;i<PORTS;i++) begin
            if(launched[i]) begin
                sum_reads+=child_read_beats[i];sum_writes+=child_write_beats[i];
                if(child_done[i]) begin
                    new_errors|=child_errors[i];new_engine_errors|=child_engine_errors[i];
                end
            end
            sum_counts+=counts[i];
            winner_enabled[i]=enabled[i];winner_tokens[i]=tokens[i];winner_logits[i]=logits[i];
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
            pair_valid<=0;
            for (int i=0;i<2;i++) begin pair_token[i]<=32'hffffffff;pair_logit[i]<=0;end
            saved_rows_full<=0; saved_first_row_full<=0;
            saved_rows<=0; saved_first_row<=0; split_chunk<=0; split_quotient<=0;
            split_remainder<=0; saved_split<=0; saved_logits_addr<=0;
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
            pair_valid<=0;
            child_hidden_addr<=cmd_hidden_addr; child_capture<=cmd_capture;
            saved_logits_addr<=cmd_logits_addr;
            saved_rows_full<=cmd_rows; saved_first_row_full<=cmd_first_row;
            for (int i=0;i<PORTS;i++) begin tokens[i]<=32'hffffffff; counts[i]<=0; logits[i]<=0; end
            state<=DESC_PREP; busy<=1;
        end else if (busy) begin
            cycles<=cycles+1;
            read_beats<=sum_reads;write_beats<=sum_writes;
            if (state==DESC_PREP) begin
                row_end<={1'b0,saved_first_row_full}+{1'b0,saved_rows_full};
                hidden_end<={1'b0,child_hidden_addr}+41'd5120;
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
                split_remainder<=3'((saved_rows>>3)%ROW_W'(PORTS));
                state<=PARTITION;
            end else if (state==PARTITION) begin
                enabled<=active; pending<=active;
                for(integer i=0;i<PORTS;i++) begin
                    child_logits_addr[i]<=saved_logits_addr+(40'(offsets[i])<<1);
                    child_first_row[i]<=32'(saved_first_row)+32'(offsets[i]);
                    child_rows[i]<=32'(partitions[i]);
                end
                state<=RUN;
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
                if ((finished & enabled)==enabled) state<=FINISH_PAIR;
            end else if (state==FINISH_PAIR) begin
                // One comparison per pair. The earlier partition wins numeric
                // ties, including +0/-0, and invalid padding never wins.
                for (int p=0;p<2;p++) begin
                    pair_valid[p]<=winner_enabled[2*p] || winner_enabled[2*p+1];
                    if (winner_enabled[2*p] &&
                        (!winner_enabled[2*p+1] ||
                         !greater(winner_logits[2*p+1],winner_logits[2*p]))) begin
                        pair_token[p]<=winner_tokens[2*p];
                        pair_logit[p]<=winner_logits[2*p];
                    end else begin
                        pair_token[p]<=winner_tokens[2*p+1];
                        pair_logit[p]<=winner_logits[2*p+1];
                    end
                end
                state<=FINISH;
            end else if (state==FINISH) begin
                completed_rows<=sum_counts;
                if (errors==0) begin
                    if (pair_valid[0] &&
                        (!pair_valid[1] || !greater(pair_logit[1],pair_logit[0]))) begin
                        selected_token<=pair_token[0];selected_logit<=pair_logit[0];
                    end else if (pair_valid[1]) begin
                        selected_token<=pair_token[1];selected_logit<=pair_logit[1];
                    end
                end
                busy<=0; done<=1; state<=IDLE;
            end
        end else if (ack) done<=0;
    end
endmodule
