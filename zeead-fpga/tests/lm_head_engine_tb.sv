`timescale 1ns / 1ps
module lm_head_engine_tb;
    logic clk=0, resetn=0, cmd_valid=0, cmd_ready, ack=0, busy, done;
    logic [31:0] cmd_first_row=0,cmd_rows=0,selected_token,completed_rows,logit_index;
    logic [2:0] errors;
    logic [15:0] selected_logit,logit_data;
    logic [127:0] hidden_data=0,weight_data=0;
    logic hidden_valid=0,hidden_last=0,hidden_ready,weight_valid=0,weight_last=0,weight_ready;
    logic logit_valid,logit_last,logit_ready=0;
    lm_head_engine dut(.*);
    always #5 clk=~clk;
    integer fd,count,parsed,n,expected_errors,hbad,wbad,commands=0;
    logic [31:0] first,expected_token;
    logic [15:0] expected_best,expected_value;
    logic [31:0] rng=32'h128256;
    task automatic tick; @(posedge clk); #1; endtask
    task automatic reset_core;
        resetn=0; tick(); resetn=1; tick();
        if(busy || done || logit_valid || hidden_ready || weight_ready)
            $fatal(1,"reset failed");
    endtask
    initial begin
        repeat(3) tick(); reset_core();
        // Cancel once during hidden loading and once with dot pipeline active.
        for(integer phase=0;phase<2;phase=phase+1) begin
            cmd_rows=1; cmd_valid=1; tick(); cmd_valid=0;
            hidden_valid=1;
            repeat(phase==0 ? 4 : 320) tick(); hidden_valid=0;
            if(phase==1) begin
                while(!weight_ready) tick(); weight_valid=1; tick(); weight_valid=0;
            end
            reset_core();
        end
        fd=$fopen("vectors.txt","r"); if(!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",count); if(parsed!=1) $fatal(1,"bad count");
        repeat(count) begin
            parsed=$fscanf(fd,"%h %d %d %h %h %d %d",first,n,expected_errors,expected_token,expected_best,hbad,wbad);
            if(parsed!=7 || !cmd_ready) $fatal(1,"bad command");
            cmd_first_row=first; cmd_rows=32'(n); cmd_valid=1; tick(); cmd_valid=0;
            if(!(expected_errors&1)) begin
                for(integer i=0;i<320;i=i+1) begin
                    parsed=$fscanf(fd,"%h",hidden_data); if(parsed!=1) $fatal(1,"missing hidden");
                    if(!hidden_ready || weight_ready) $fatal(1,"hidden admission");
                    hidden_last=(i==319) ^ (hbad!=0 && i==0); hidden_valid=1;
                    tick(); hidden_valid=0;
                    if(i%13==0) tick();
                end
                for(integer row=0;row<n;row=row+1) begin
                    parsed=$fscanf(fd,"%h",expected_value); if(parsed!=1) $fatal(1,"missing logit");
                    for(integer i=0;i<320;i=i+1) begin
                        parsed=$fscanf(fd,"%h",weight_data); if(parsed!=1) $fatal(1,"missing weights");
                        rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                        if(commands%2) repeat(rng[1:0]) tick();
                        while(!weight_ready) tick();
                        if(hidden_ready) $fatal(1,"hidden cache overwritten during dot");
                        hidden_valid=1; hidden_data=~hidden_data;
                        weight_valid=1; weight_last=(row==n-1 && i==319) ^ (wbad!=0 && row==0 && i==0);
                        cmd_valid=i==17; ack=i==18; cmd_first_row=128256; cmd_rows=0;
                        tick(); weight_valid=0; hidden_valid=0; cmd_valid=0; ack=0;
                    end
                    while(!logit_valid) tick();
                    repeat(7) begin
                        if(logit_data!==expected_value || logit_index!==first+row ||
                           logit_last!==(row==n-1) || completed_rows!==32'(row) ||
                           !busy || done || hidden_ready || selected_token!==32'hffffffff)
                            $fatal(1,"case %d row %d logit/order/backpressure error: %h expected %h",commands,row,logit_data,expected_value);
                        tick();
                    end
                    logit_ready=1; tick(); logit_ready=0;
                end
            end
            if(!done || busy || errors!==3'(expected_errors) || selected_token!==expected_token ||
               selected_logit!==expected_best || completed_rows!==32'((expected_errors&1) ? 0 : n))
                $fatal(1,"case %d selection/status error: token %d expected %d errors %d expected %d",commands,selected_token,expected_token,errors,expected_errors);
            repeat(3) tick(); if(!done) $fatal(1,"done not held");
            ack=1; tick(); ack=0; if(done) $fatal(1,"ACK failed");
            commands=commands+1;
        end
        $display("PASS: %0d cached LM-head engine commands",commands); $finish;
    end
    initial begin #100000000; $fatal(1,"watchdog"); end
endmodule
