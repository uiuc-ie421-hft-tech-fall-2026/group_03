`timescale 1ns / 1ps
module lm_head_partition_controller_tb;
    import bitnet_board_pkg::*;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_capture=0,ack=0,busy,done;
    logic [39:0] cmd_hidden_addr,cmd_logits_addr,child_hidden_addr,child_logits_addr[2];
    logic [31:0] cmd_first_row,cmd_rows,selected_token,completed_rows,cycles,read_beats,write_beats;
    logic [15:0] selected_logit;
    logic [3:0] errors,child_errors[2];
    logic [2:0] engine_errors,child_engine_errors[2];
    logic [1:0] child_cmd_valid,child_cmd_ready,child_done;
    logic [31:0] child_first_row[2],child_rows[2],child_token[2],child_completed_rows[2],
                 child_read_beats[2],child_write_beats[2];
    logic child_capture;
    logic [15:0] child_logit[2];
    logic [3:0] inject[2];
    logic [15:0] values[2];
    integer remaining[2],delay_cycles[2],accepts[2],tick=0,commands=0;
    integer nleft,nright,start0,start1;
    logic [39:0] expected_x,expected_y;
    logic [31:0] expected_first;
    logic expected_capture;
    lm_head_partition_controller dut(.*);
    assign child_cmd_ready[0]=resetn && remaining[0]==0 && tick%3==0;
    assign child_cmd_ready[1]=resetn && remaining[1]==0 && tick%5==0;
    always @(posedge clk) begin
        tick<=tick+1;
        for(integer i=0;i<2;i++) begin
            if(!resetn) begin
                remaining[i]<=0; accepts[i]<=0; child_done[i]<=0;
                child_errors[i]<=0; child_engine_errors[i]<=0; child_token[i]<=0;
                child_logit[i]<=0; child_completed_rows[i]<=0;
                child_read_beats[i]<=0; child_write_beats[i]<=0;
            end else if(child_cmd_valid[i] && child_cmd_ready[i]) begin
                if(child_hidden_addr!==expected_x || child_capture!==expected_capture ||
                   child_logits_addr[i]!==expected_y+40'(i ? nleft*2 : 0) ||
                   child_rows[i]!==32'(i ? nright : nleft) ||
                   child_first_row[i]!==expected_first+32'(i ? nleft : 0))
                    $fatal(1,"partition descriptor wrong on child %d",i);
                remaining[i]<=delay_cycles[i]; accepts[i]<=accepts[i]+1;
                child_done[i]<=0; child_errors[i]<=0; child_engine_errors[i]<=0;
                child_token[i]<=child_first_row[i]; child_logit[i]<=values[i];
                child_completed_rows[i]<=child_rows[i];
                child_read_beats[i]<=320+320*child_rows[i];
                child_write_beats[i]<=child_capture ? (child_rows[i]+7)/8 : 0;
            end else if(remaining[i]!=0) begin
                remaining[i]<=remaining[i]-1;
                if(remaining[i]==1) begin
                    child_done[i]<=1; child_errors[i]<=inject[i];
                    child_engine_errors[i]<=inject[i][3] ? (i ? 3'b100 : 3'b001) : 3'b000;
                end
            end
        end
    end
    task automatic launch;
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"parent not ready"); cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish;
        wait(done); @(negedge clk); #1;
        if(busy || remaining[0] || remaining[1]) $fatal(1,"parent completed before drain");
        repeat(3) @(negedge clk); #1;
        if(!done) $fatal(1,"completion not held");
        ack=1; @(negedge clk); #1; ack=0;
        if(done) $fatal(1,"ACK failed"); commands++;
    endtask
    task automatic run_case(input integer rows,cap,inplace,right_wins);
        cmd_first_row=123; cmd_rows=32'(rows); cmd_capture=cap!=0;
        cmd_hidden_addr=40'(SCRATCH_BASE+4096);
        cmd_logits_addr=inplace ? cmd_hidden_addr : 40'(SCRATCH_BASE+16384);
        expected_first=cmd_first_row; expected_x=cmd_hidden_addr; expected_y=cmd_logits_addr;
        expected_capture=cmd_capture;
        nleft=rows>8 && !inplace ? ((rows/2+7)/8)*8 : rows; nright=rows-nleft;
        start0=accepts[0]; start1=accepts[1];
        launch();
        // Busy writes must neither replace the transaction nor acknowledge it.
        cmd_first_row=32'hffffffff; cmd_rows=0; cmd_hidden_addr=0; cmd_logits_addr=0;
        cmd_capture=!cmd_capture; cmd_valid=1; ack=1;
        repeat(4) @(negedge clk); #1; cmd_valid=0; ack=0;
        finish();
        if(accepts[0]!=start0+1 || accepts[1]!=start1+(nright!=0)) $fatal(1,"wrong child launch count");
        if(completed_rows!==32'(rows) || read_beats!==32'(rows*320+320*(1+(nright!=0))) ||
           write_beats!==32'(cap ? (rows+7)/8 : 0)) $fatal(1,"aggregate counters wrong");
        if(errors!==(inject[0] | (nright ? inject[1] : 4'd0))) $fatal(1,"fault OR failed");
        if(engine_errors!==((inject[0][3] ? 3'b001 : 3'b000) |
                            (nright && inject[1][3] ? 3'b100 : 3'b000))) $fatal(1,"engine detail OR failed");
        if(errors) begin
            if(selected_token!==32'hffffffff || selected_logit!==0) $fatal(1,"fault selected a token");
        end else if(selected_token!==123+32'(right_wins && nright ? nleft : 0) ||
                    selected_logit!==values[right_wins && nright ? 1 : 0]) $fatal(1,"incorrect argmax/tie");
    endtask
    initial begin
        delay_cycles[0]=24; delay_cycles[1]=7; inject[0]=0; inject[1]=0;
        values[0]=16'h3f80; values[1]=16'h4000;
        repeat(3) @(negedge clk); #1; resetn=1;
        for(integer n=1;n<=33;n++) begin
            run_case(n,1,0,1); run_case(n,0,0,1);
        end
        run_case(128133,0,0,1); // final row is exactly VOCAB_SIZE-1
        run_case(19,1,1,0); // in-place fallback keeps the existing DMA contract
        delay_cycles[0]=7; delay_cycles[1]=31;
        values[0]=16'h4000; values[1]=16'h4000; run_case(19,1,0,0);
        values[0]=16'h8000; values[1]=0; run_case(19,1,0,0);
        values[0]=0; values[1]=16'h8000; run_case(19,1,0,0);
        values[0]=16'hc000; values[1]=16'hbf80; run_case(19,1,0,1);
        values[0]=16'hbf80; values[1]=16'hc000; run_case(19,1,0,0);
        values[0]=16'hbf80; values[1]=0; run_case(19,1,0,1);
        values[0]=16'h7f80; values[1]=16'h7f80; run_case(19,1,0,0);
        for(integer i=0;i<4;i++) begin
            inject[0]=4'(1<<i); inject[1]=0; run_case(19,1,0,0);
            inject[0]=0; inject[1]=4'(1<<i); run_case(19,1,0,0);
        end
        inject[0]=2; inject[1]=12; delay_cycles[0]=40; delay_cycles[1]=40;
        run_case(19,1,0,0);
        inject[0]=8; inject[1]=8; run_case(19,1,0,0);
        inject[0]=0; inject[1]=0; run_case(19,1,0,0);
        // Whole-command bounds must reject before either child starts.
        for(integer i=0;i<9;i++) begin
            cmd_first_row=0; cmd_rows=32; cmd_capture=1;
            cmd_hidden_addr=40'(SCRATCH_BASE+4096); cmd_logits_addr=40'(SCRATCH_BASE+16384);
            case(i)
                0: cmd_rows=0;
                1: cmd_first_row=128240;
                2: cmd_first_row=32'hffffffff;
                3: cmd_hidden_addr=40'(SCRATCH_BASE+1);
                4: cmd_hidden_addr=40'(SCRATCH_BASE+SCRATCH_BYTES-16);
                5: cmd_logits_addr=40'(SCRATCH_BASE+SCRATCH_BYTES-16);
                6: cmd_logits_addr=40'(SCRATCH_BASE-16);
                7: cmd_rows=32'h10000000;
                8: cmd_first_row=32'h10000000;
            endcase
            start0=accepts[0]; start1=accepts[1]; launch();
            cmd_first_row=123; cmd_rows=19; cmd_hidden_addr=expected_x;
            cmd_logits_addr=expected_y; cmd_capture=0;
            finish();
            if(cycles!==2) $fatal(1,"invalid descriptor validation cadence");
            if(errors!==1 || selected_token!==32'hffffffff || accepts[0]!=start0 || accepts[1]!=start1)
                $fatal(1,"invalid descriptor launched child");
        end
        // Reset parent and children together during active execution, then reuse.
        cmd_first_row=123;cmd_rows=19;cmd_capture=0;
        cmd_hidden_addr=expected_x;cmd_logits_addr=expected_y;
        expected_capture=0;nleft=16;nright=3;
        launch(); wait(remaining[0]!=0 && remaining[1]!=0);
        @(negedge clk); #1;resetn=0;repeat(3) @(negedge clk); #1;resetn=1;
        if(busy || done || child_cmd_valid) $fatal(1,"joint reset failed");
        run_case(19,0,0,0);
        $display("PASS: %0d partition controller commands",commands); $finish;
    end
    initial begin #1000000; $fatal(1,"watchdog"); end
endmodule
