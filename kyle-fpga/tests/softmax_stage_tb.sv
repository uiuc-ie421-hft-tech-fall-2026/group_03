`timescale 1ns / 1ps
// Identical rows through the baseline and four-engine pipelines, without stream stalls.
module softmax_stage_tb;
    logic clk=0,resetn=0,cmd_valid=0,ack=0,in_valid=0,in_last=0,out_ready=1;
    always #5 clk=~clk;
    logic [12:0] cmd_length=0;
    logic [15:0] in_score=0,b_probability,c_probability;
    logic b_cmd_ready,c_cmd_ready,b_busy,c_busy,b_done,c_done;
    logic b_in_ready,c_in_ready,b_valid,c_valid,b_last,c_last;
    logic [2:0] b_errors,c_errors;
    softmax_row_engine_baseline baseline(
        .clk(clk),.resetn(resetn),.cmd_valid(cmd_valid),.cmd_ready(b_cmd_ready),.cmd_length(cmd_length),
        .ack(ack),.busy(b_busy),.done(b_done),.errors(b_errors),.in_score(in_score),.in_valid(in_valid),
        .in_last(in_last),.in_ready(b_in_ready),.out_probability(b_probability),.out_valid(b_valid),
        .out_last(b_last),.out_ready(out_ready));
    softmax_row_engine candidate(
        .clk(clk),.resetn(resetn),.cmd_valid(cmd_valid),.cmd_ready(c_cmd_ready),.cmd_length(cmd_length),
        .ack(ack),.busy(c_busy),.done(c_done),.errors(c_errors),.in_score(in_score),.in_valid(in_valid),
        .in_last(in_last),.in_ready(c_in_ready),.out_probability(c_probability),.out_valid(c_valid),
        .out_last(c_last),.out_ready(out_ready));
    logic [17:0] commands[0:31];
    logic [15:0] inputs[0:511],outputs[0:511];
    integer count,elements,base=0,n,flags,wanted,received_b,received_c,elapsed,b_cycle,c_cycle,file;
    initial begin
        if(!$value$plusargs("CASES=%d",count) || !$value$plusargs("ELEMENTS=%d",elements) ||
           count>32 || elements>512) $fatal(1,"Missing/oversized short vectors");
        $readmemh("commands.hex",commands,0,count-1);
        $readmemh("inputs.hex",inputs,0,elements-1); $readmemh("outputs.hex",outputs,0,elements-1);
        file=$fopen("latency.jsonl","w"); if(!file) $fatal(1,"Latency output unavailable");
        repeat(3) @(negedge clk); #1; resetn=1;
        for(integer row=0;row<count;row++) begin
            @(negedge clk); #1;
            if(!b_cmd_ready || !c_cmd_ready) $fatal(1,"Command not ready");
            n=commands[row][12:0]; flags=commands[row][14:13]; wanted=commands[row][17:15];
            if(n>32) $fatal(1,"Long row not permitted");
            cmd_length=n; cmd_valid=1;
            @(negedge clk); #1; cmd_valid=0; cmd_length=0;
            for(integer index=0;index<n;index++) begin
                if(!b_in_ready || !c_in_ready) $fatal(1,"Row inputs diverged");
                in_valid=1; in_score=inputs[base+index];
                in_last=!(flags&2) && (index==n-1 || ((flags&1) && index==3));
                @(negedge clk); #1;
            end
            in_valid=0; in_score=16'h7fc0; in_last=0;
            received_b=0; received_c=0; b_cycle=-1; c_cycle=-1;
            for(elapsed=0;elapsed<20000;elapsed++) begin
                if(b_valid) begin
                    if(received_b>=n || b_probability!==outputs[base+received_b] || b_last!==(received_b==n-1))
                        $fatal(1,"Baseline row%0d probability%0d mismatch",row,received_b);
                    received_b++;
                end
                if(c_valid) begin
                    if(received_c>=n || c_probability!==outputs[base+received_c] || c_last!==(received_c==n-1))
                        $fatal(1,"Candidate row%0d probability%0d mismatch",row,received_c);
                    received_c++;
                end
                if(b_done && b_cycle<0) b_cycle=elapsed;
                if(c_done && c_cycle<0) c_cycle=elapsed;
                if(b_cycle>=0 && c_cycle>=0) break;
                @(negedge clk); #1;
            end
            if(b_cycle<0 || c_cycle<0 || b_busy || c_busy || received_b!=n || received_c!=n ||
               b_errors!==wanted[2:0] || c_errors!==wanted[2:0]) $fatal(1,"Row completion mismatch");
            if((wanted&4) && c_cycle!=b_cycle)
                $fatal(1,"Poison bypass latency changed on row%0d",row);
            $fdisplay(file,"{\"row\":%0d,\"tokens\":%0d,\"baseline_cycles\":%0d,\"candidate_cycles\":%0d,\"added_cycles\":%0d,\"errors\":%0d}",row,n,b_cycle,c_cycle,c_cycle-b_cycle,wanted);
            base+=n;
        end
        $fclose(file);
        $display("PASS: %0d short softmax rows / %0d exact baseline and host probabilities; poison bypass unchanged",count,elements);
        $finish;
    end
endmodule
