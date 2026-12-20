`timescale 1ns / 1ps
module attention_head_tb #(parameter integer WEIGHTED_DIMENSIONS=4);
    defparam dut.values.DIMENSIONS_PER_ISSUE=WEIGHTED_DIMENSIONS;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [12:0] cmd_tokens=0,cmd_position=0;
    logic [2:0] errors,valid=0,last=0,ready;
    logic [127:0] data[0:2],out_data;
    logic out_valid,out_last,out_ready=0;
    attention_head_engine dut(.clk(clk),.resetn(resetn),.cmd_valid(cmd_valid),.cmd_ready(cmd_ready),
        .cmd_tokens(cmd_tokens),.cmd_position(cmd_position),.ack(ack),.busy(busy),.done(done),.errors(errors),
        .q_data(data[0]),.k_data(data[1]),.v_data(data[2]),
        .q_valid(valid[0]),.k_valid(valid[1]),.v_valid(valid[2]),
        .q_last(last[0]),.k_last(last[1]),.v_last(last[2]),
        .q_ready(ready[0]),.k_ready(ready[1]),.v_ready(ready[2]),
        .out_data(out_data),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready));
    logic [34:0] commands[0:511];
    logic [127:0] queries[0:8191],keys[0:524287],values[0:524287],outputs[0:8191];
    logic [15:0] probabilities[0:32767];
    integer count,tokens,case_index,length,flags,base=0,indices[0:2],prob_index,out_index,cycles=0;
    logic active=0,stalled=0,prob_stalled=0;
    logic [2:0] fire=0;
    logic [128:0] held;
    logic [16:0] held_probability;
    logic [31:0] rng=32'h127beef;
    integer profile_file,profile_cycles,qk_busy_cycles,weighted_issue_cycles;
    integer last_score_cycle,first_probability_cycle,probability_blocked_cycles;
    always @(negedge clk) begin
        if (active && resetn) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<9;
            for (integer s=0;s<3;s++) if (!valid[s] || fire[s]) begin
                valid[s]=indices[s]<(s==0 ? 16 : length*16) && rng[4+s*4+:4]<12;
                if (valid[s]) begin
                    case(s)
                        0:data[s]=queries[case_index*16+indices[s]];
                        1:data[s]=keys[base*16+indices[s]];
                        2:data[s]=values[base*16+indices[s]];
                    endcase
                    last[s]=!(flags&(2<<(2*s))) && (indices[s]==(s==0 ? 15 : length*16-1) ||
                            ((flags&(1<<(2*s))) && indices[s]==3));
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        // Keep a finite watchdog proportional to fixture volume, including stalls.
        if (cycles>tokens*1024+count*1024+10000) $fatal(1,"Attention head timeout");
        if (active && resetn) begin
            profile_cycles++;
            if (dut.probabilities.qk_busy) qk_busy_cycles++;
            if (dut.values.issue) weighted_issue_cycles++;
            if (dut.probabilities.score_valid && dut.probabilities.score_ready && dut.probabilities.score_last)
                last_score_cycle=profile_cycles;
            if (dut.probability_valid && dut.probability_accept && first_probability_cycle==0)
                first_probability_cycle=profile_cycles;
            if (dut.probability_valid && !dut.probability_accept) probability_blocked_cycles++;
            if (stalled && (!out_valid || {out_last,out_data}!==held)) $fatal(1,"Attention output changed while blocked");
            stalled=out_valid&&!out_ready; held={out_last,out_data};
            if (prob_stalled && (!dut.probability_valid || {dut.probability_last,dut.probability}!==held_probability))
                $fatal(1,"Internal probability changed while weighted V stalled");
            prob_stalled=dut.probability_valid&&!dut.probability_accept;
            held_probability={dut.probability_last,dut.probability};
            fire=valid&ready;
            for (integer s=0;s<3;s++) if (fire[s]) indices[s]++;
            if (dut.probability_valid&&dut.probability_accept) begin
                if (prob_index>=length || dut.probability!==probabilities[base+prob_index] || dut.probability_last!==(prob_index==length-1))
                    $fatal(1,"Attention probability mismatch command %0d index %0d",case_index,prob_index);
                prob_index++;
            end
            if (out_valid&&out_ready) begin
                if (out_index>=16 || prob_index!=length || indices[0]!=16 || indices[1]!=length*16 || indices[2]!=length*16 ||
                    out_data!==outputs[case_index*16+out_index] || out_last!==(out_index==15))
                    $fatal(1,"Attention head mismatch command %0d beat %0d got=%h expected=%h",case_index,out_index,out_data,outputs[case_index*16+out_index]);
                out_index++;
            end
        end
    end
    task automatic command(input integer n,pos);
        @(negedge clk); #1; if (!cmd_ready) $fatal(1,"Attention command not ready");
        cmd_tokens=n; cmd_position=pos; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_tokens=0; cmd_position=8191;
    endtask
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || cmd_ready || ready!=0 || out_valid) $fatal(1,"Attention reset interface invalid");
        resetn=1;
    endtask
    task automatic ones(input integer stream,beats);
        for (integer i=0;i<beats;i++) begin
            @(negedge clk); #1; valid[stream]=1; data[stream]={8{16'h3f80}}; last[stream]=i==15;
            do @(posedge clk); while (!ready[stream]);
        end
        @(negedge clk); #1; valid[stream]=0;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || !$value$plusargs("TOKENS=%d",tokens) || count>512 || tokens>32768)
            $fatal(1,"Missing/oversized head vectors");
        $readmemh("commands.hex",commands,0,count-1); $readmemh("q.hex",queries,0,count*16-1);
        $readmemh("k.hex",keys,0,tokens*16-1); $readmemh("v.hex",values,0,tokens*16-1);
        $readmemh("probabilities.hex",probabilities,0,tokens-1); $readmemh("outputs.hex",outputs,0,count*16-1);
        profile_file=$fopen("phase-profile.jsonl","w");
        if (!profile_file) $fatal(1,"Cannot open attention phase profile");
        reset_core();
        for (case_index=0;case_index<count;case_index++) begin
            length=commands[case_index][12:0]; flags=commands[case_index][31:26];
            for (integer s=0;s<3;s++) indices[s]=0;
            prob_index=0; out_index=0; fire=0; stalled=0; prob_stalled=0;
            profile_cycles=0; qk_busy_cycles=0; weighted_issue_cycles=0;
            last_score_cycle=0; first_probability_cycle=0; probability_blocked_cycles=0;
            command(length,commands[case_index][25:13]); active=1; wait(done); @(negedge clk); #1;
            active=0; valid=0; out_ready=0;
            if (busy || !cmd_ready || out_index!=16 || errors!==commands[case_index][34:32])
                $fatal(1,"Attention completion mismatch command %0d errors=%h",case_index,errors);
            if (weighted_issue_cycles*dut.values.DIMENSIONS_PER_ISSUE!=length*128 || last_score_cycle<=0 ||
                first_probability_cycle<=last_score_cycle || first_probability_cycle>=profile_cycles)
                $fatal(1,"Attention phase profile invariant failed command %0d",case_index);
            $fdisplay(profile_file,"{\"case\":%0d,\"tokens\":%0d,\"position\":%0d,\"observed_cycles\":%0d,\"qk_busy_cycles\":%0d,\"last_score_cycle\":%0d,\"first_probability_cycle\":%0d,\"weighted_issue_cycles\":%0d,\"weighted_dimensions_per_issue\":%0d,\"probability_blocked_cycles\":%0d}",
                case_index,length,commands[case_index][25:13],profile_cycles,qk_busy_cycles,
                last_score_cycle,first_probability_cycle,weighted_issue_cycles,dut.values.DIMENSIONS_PER_ISSUE,probability_blocked_cycles);
            base+=length;
        end
        for (integer i=0;i<4;i++) begin
            command(i==0 ? 0 : i==1 ? 4097 : 5,i==2 ? 5 : i==3 ? 8191 : 0);
            if (!done || busy || errors!=1 || ready!=0 || out_valid) $fatal(1,"Invalid attention descriptor accepted");
        end
        ack=1; @(negedge clk); #1; ack=0; if (done) $fatal(1,"Attention ACK failed");
        command(1,0); ones(0,4); reset_core();
        command(1,0); ones(0,16); ones(1,16);
        wait(!dut.probabilities.softmax.divide_ready); repeat(3) @(negedge clk); reset_core();
        command(1,0); ones(0,16); ones(1,16); ones(2,4); reset_core();
        command(1,0); ones(0,16); ones(1,16); ones(2,16); wait(out_valid); repeat(12) @(negedge clk); #1;
        if (done || !busy || out_data!={8{16'h3f80}} || errors) $fatal(1,"Attention blocked completion incorrect");
        reset_core(); command(1,0); ones(0,16); ones(1,16); ones(2,16);
        for (integer i=0;i<16;i++) begin
            wait(out_valid); @(negedge clk); #1;
            if (out_data!={8{16'h3f80}} || out_last!==(i==15) || errors) $fatal(1,"Attention reset recovery failed");
            out_ready=1; @(negedge clk); #1; out_ready=0;
        end
        if (!done || busy || out_valid) $fatal(1,"Attention output did not drain");
        $display("PASS: %0d complete attention heads, %0d probabilities, %0d output elements, descriptors, stalls and reset",count,tokens,count*128);
        $fclose(profile_file);
        $finish;
    end
endmodule
