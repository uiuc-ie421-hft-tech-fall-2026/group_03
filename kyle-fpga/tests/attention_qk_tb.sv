`timescale 1ns / 1ps
module attention_qk_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [12:0] cmd_tokens=0,cmd_position=0;
    logic [2:0] errors;
    logic [127:0] q_data=0,k_data=0;
    logic q_valid=0,q_last=0,k_valid=0,k_last=0,q_ready,k_ready;
    logic [15:0] out_score;
    logic out_valid,out_last,out_ready=0;
`ifdef SOFTMAX_PIPELINE
    attention_probability_engine dut(.out_probability(out_score),.*);
    localparam logic [15:0] ONE_RESULT=16'h3f80;
`else
    attention_qk_engine dut(.*);
    localparam logic [15:0] ONE_RESULT=16'h4135;
`endif
    logic [32:0] commands[0:63];
    logic [127:0] queries[0:1023],keys[0:262143];
    logic [15:0] scores[0:16383];
    integer count,total_tokens,case_index,q_index,k_index,out_index;
    integer q_base=0,k_base=0,score_base=0,length,flags,cycles=0,start_cycles;
    logic active=0,q_fire=0,k_fire=0,stalled=0;
    logic [16:0] held;
    logic [31:0] rng=32'h4096abc;
    always @(negedge clk) begin
        if (active && resetn) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<9;
            if (!q_valid || q_fire) begin
                q_valid=q_index<16 && rng[7:4]<12;
                if (q_index<16) begin
                    q_data=queries[q_base+q_index];
                    q_last=!(flags&2) && (q_index==15 || ((flags&1) && q_index==3));
                end
            end
            if (!k_valid || k_fire) begin
                k_valid=k_index<length*16 && rng[11:8]<12;
                if (k_index<length*16) begin
                    k_data=keys[k_base+k_index];
                    k_last=!(flags&8) && (k_index==length*16-1 || ((flags&4) && k_index==3));
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>4000000) $fatal(1,"QK timeout");
        if (active && resetn) begin
            if (stalled && (!out_valid || {out_last,out_score}!==held))
                $fatal(1,"QK output changed while stalled");
            stalled=out_valid&&!out_ready; held={out_last,out_score};
            q_fire=q_valid&&q_ready; k_fire=k_valid&&k_ready;
            if (q_fire) q_index++;
            if (k_fire) k_index++;
            if (busy && cmd_ready) $fatal(1,"QK accepts a command while busy");
            if (out_valid&&out_ready) begin
                if (out_index>=length || out_score!==scores[score_base+out_index] ||
                    out_last!==(out_index==length-1) || q_index!=16 || k_index<(out_index+1)*16)
                    $fatal(1,"QK mismatch command %0d score %0d got=%h expected=%h last=%b",
                        case_index,out_index,out_score,scores[score_base+out_index],out_last);
                out_index++;
            end
        end
    end
    task automatic command(input integer n,pos);
        @(negedge clk); #1;
        if (!cmd_ready) $fatal(1,"QK command not ready");
        cmd_tokens=n; cmd_position=pos; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        cmd_tokens=0; cmd_position=8191; // Must not alter a latched command.
    endtask
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; q_valid=0; k_valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || out_valid || q_ready || k_ready || cmd_ready)
            $fatal(1,"QK reset state invalid");
        resetn=1;
    endtask
    task automatic one_query(input integer beats);
        for (integer i=0;i<beats;i++) begin
            @(negedge clk); #1; q_valid=1; q_data={8{16'h3f80}}; q_last=i==15;
            do @(posedge clk); while (!q_ready);
        end
        @(negedge clk); #1; q_valid=0;
    endtask
    task automatic one_key(input integer beats);
        for (integer i=0;i<beats;i++) begin
            @(negedge clk); #1; k_valid=1; k_data={8{16'h3f80}}; k_last=i==beats-1;
            do @(posedge clk); while (!k_ready);
        end
        @(negedge clk); #1; k_valid=0;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || !$value$plusargs("TOKENS=%d",total_tokens) ||
            count>64 || total_tokens>16384) $fatal(1,"Missing/oversized QK vectors");
        $readmemh("commands.hex",commands,0,count-1);
        $readmemh("q.hex",queries,0,count*16-1);
        $readmemh("k.hex",keys,0,total_tokens*16-1);
        $readmemh("scores.hex",scores,0,total_tokens-1);
        reset_core();
        for (case_index=0;case_index<count;case_index++) begin
            length=commands[case_index][12:0]; flags=commands[case_index][29:26];
            q_index=0; k_index=0; out_index=0; q_fire=0; k_fire=0; stalled=0;
            start_cycles=cycles;
            command(length,commands[case_index][25:13]); active=1;
            wait(done); @(negedge clk); #1; active=0; q_valid=0; k_valid=0; out_ready=0;
            if (busy || !cmd_ready || q_index!=16 || k_index!=length*16 || out_index!=length ||
                errors!==commands[case_index][32:30]) $fatal(1,"QK completion mismatch %0d errors=%h",case_index,errors);
            $display("PROFILE case=%0d tokens=%0d cycles=%0d q_beats=%0d k_beats=%0d scores=%0d",case_index,length,cycles-start_cycles,q_index,k_index,out_index);
            q_base+=16; k_base+=length*16; score_base+=length;
        end
        // Invalid descriptors cannot consume Q/K or generate an output.
        for (integer i=0;i<4;i++) begin
            command(i==0 ? 0 : i==1 ? 4097 : 5,i==2 ? 5 : i==3 ? 8191 : 0);
            if (!done || busy || errors!=1 || q_ready || k_ready || out_valid)
                $fatal(1,"Invalid QK descriptor accepted");
        end
        ack=1; @(negedge clk); #1; ack=0;
        if (done) $fatal(1,"QK acknowledgement failed");
        command(1,0); one_query(5); reset_core();
        command(1,0); one_query(16); one_key(7); reset_core();
        command(1,0); one_query(16); one_key(16);
        repeat(21) @(negedge clk); reset_core();
        command(1,0); one_query(16); one_key(16);
        wait(out_valid); repeat(12) @(negedge clk); #1;
        if (done || !busy || !out_last || out_score!=ONE_RESULT || errors)
            $fatal(1,"Blocked QK completion incorrect");
        reset_core(); command(1,0); one_query(16); one_key(16); wait(out_valid);
        @(negedge clk); #1;
        if (out_score!=ONE_RESULT || errors) $fatal(1,"QK reset recovery failed");
        out_ready=1; @(negedge clk); #1;
        if (!done || busy || out_valid) $fatal(1,"QK completion did not drain");
`ifndef SOFTMAX_PIPELINE
        // Exercise reset throughout both interleaved accumulation lanes,
        // pipeline drain, scaling and the blocked first score.
        out_ready=0;
        for (integer delay_cycles=0;delay_cycles<280;delay_cycles++) begin
            command(2,1); one_query(16); one_key(32);
            repeat(delay_cycles) @(negedge clk);
            reset_core();
        end
        command(2,1); one_query(16); one_key(32);
        for (integer lane=0;lane<2;lane++) begin
            wait(out_valid); repeat(12) @(negedge clk); #1;
            if (done || !busy || out_score!=ONE_RESULT || out_last!=(lane==1) || errors)
                $fatal(1,"Interleaved QK blocked score mismatch lane %0d",lane);
            out_ready=1; @(negedge clk); #1; out_ready=0;
        end
        if (!done || busy || out_valid) $fatal(1,"Interleaved QK pair did not drain");
`endif
`ifdef SOFTMAX_PIPELINE
        $display("PASS: %0d QK/softmax commands, %0d probabilities, four invalid descriptors, stalls and reset",count,total_tokens);
`else
        $display("PASS: %0d QK commands, %0d scores, four invalid descriptors, stalls and reset",count,total_tokens);
`endif
        $finish;
    end
endmodule
