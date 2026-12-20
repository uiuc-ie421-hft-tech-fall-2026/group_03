`timescale 1ns / 1ps
module lm_head_stream_engine_tb;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    always #5 clk=~clk;
    logic [31:0] cmd_first_row=0,cmd_rows=0,selected_token,completed_rows,logit_index;
    logic [2:0] errors;
    logic [15:0] selected_logit,logit_data;
    logic [127:0] hidden_data=0,weight_data=0;
    logic hidden_valid=0,hidden_last=0,hidden_ready;
    logic weight_valid=0,weight_last=0,weight_ready;
    logic logit_valid,logit_last,logit_ready=1;
    integer received=0,first;
    integer completed_product_rows=0,finalizer_age=-1;
    localparam logic [127:0] ONES={8{16'h3f80}};
    lm_head_engine dut(.*);
    always @(posedge clk) if(resetn) begin
        if(dut.dot.out_valid) begin
            if(finalizer_age>=0)
                $display("PROFILE: first_row=%0d product_row=%0d finalizer_cycles=%0d",
                         first,completed_product_rows,finalizer_age);
            finalizer_age=-1;
        end
        else if(finalizer_age>=0) begin
            finalizer_age=finalizer_age+1;
            if(finalizer_age>60) $fatal(1,"serialized finalizer exceeded 60 clocks");
        end
        if((dut.dot.fin_state==dut.dot.FIN_READ ||
            dut.dot.fin_state==dut.dot.FIN_PAIR) &&
           dut.dot.final_bank===dut.dot.write_bank)
            $fatal(1,"finalizer read bank overlaps current write bank");
        if(dut.dot.valid[3] && dut.dot.first_pipe[3] &&
           dut.dot.write_bank!==1'(completed_product_rows))
            $fatal(1,"first product used wrong ping-pong bank");
        if(dut.dot.valid[3] && dut.dot.last_pipe[3]) begin
            logic old_bank;
            old_bank=dut.dot.write_bank;
            if(dut.dot.fin_state!=dut.dot.FIN_IDLE)
                $fatal(1,"last product reached occupied finalizer");
            completed_product_rows=completed_product_rows+1;
            finalizer_age=0;
            #1;
            if(dut.dot.final_bank!==old_bank || dut.dot.write_bank===old_bank)
                $fatal(1,"completed row bank was not reserved and swapped");
        end
    end
    always @(posedge clk) if(resetn && logit_valid && logit_ready) begin
        if(logit_data!==(received==1 ? 16'h0000 : 16'h4520) ||
           logit_index!==32'(first+received) ||
           logit_last!==(received==2))
            $fatal(1,"logit %0d: value=%h index=%0d last=%b",received,logit_data,logit_index,logit_last);
        received=received+1;
    end
    task automatic start(input integer start_row);
        first=start_row; received=0;
        completed_product_rows=0;
        finalizer_age=-1;
        @(negedge clk); cmd_first_row=32'(start_row); cmd_rows=3; cmd_valid=1;
        @(negedge clk); cmd_valid=0;
        for(integer i=0;i<320;i++) begin
            hidden_data=ONES; hidden_last=i==319; hidden_valid=1;
            #1; if(!hidden_ready) $fatal(1,"hidden stall");
            @(negedge clk);
        end
        hidden_valid=0;
        while(!weight_ready) @(negedge clk);
    endtask
    task automatic send_beat(input integer beat, input logic expect_ready);
        weight_data=(beat>=320 && beat<640) ? 128'd0 : ONES;
        weight_last=beat==959; weight_valid=1;
        #1;
        if(weight_ready!==expect_ready)
            $fatal(1,"beat %0d ready=%b expected=%b",beat,weight_ready,expect_ready);
        @(negedge clk);
    endtask
    task automatic finish;
        weight_valid=0;
        wait(done); @(negedge clk);
        if(busy || errors || received!=3 || completed_rows!=3 ||
           selected_token!==32'(first) || selected_logit!==16'h4520)
            $fatal(1,"completion/result mismatch");
        ack=1; @(negedge clk); ack=0;
        if(done) $fatal(1,"ACK failed");
    endtask
    initial begin
        repeat(3) @(negedge clk); resetn=1;
        start(17);
        // One accepted beat per cycle through both row boundaries.
        for(integer beat=0;beat<960;beat++) send_beat(beat,1);
        finish();
        logit_ready=0;
        start(29);
        for(integer beat=0;beat<959;beat++) send_beat(beat,1);
        // The engine logit slot and the dot output slot are both occupied.
        weight_data=ONES; weight_last=1; weight_valid=1;
        repeat(8) begin
            #1; if(weight_ready!==0 || !logit_valid)
                $fatal(1,"blocked output did not hold next row's final beat: ready=%b logit=%b count=%0d fin=%0d received=%0d",
                       weight_ready,logit_valid,dut.dot.count,dut.dot.fin_state,received);
            @(negedge clk);
        end
        logit_ready=1;
        send_beat(959,1);
        finish();
        $display("PASS: continuous 3-row stream and blocked-output row boundary");
        $finish;
    end
    initial begin #1000000; $fatal(1,"stream watchdog"); end
endmodule
