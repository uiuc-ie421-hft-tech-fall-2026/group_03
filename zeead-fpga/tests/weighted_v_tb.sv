`timescale 1ns / 1ps
module weighted_v_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [12:0] cmd_tokens=0;
    logic [2:0] errors;
    logic [15:0] p_data=0;
    logic p_valid=0,p_last=0,p_ready;
    logic [127:0] v_data=0,out_data;
    logic v_valid=0,v_last=0,v_ready,out_valid,out_last,out_ready=0;
    attention_weighted_v dut(.*);
    logic [19:0] commands[0:255];
    logic [15:0] probabilities[0:131071];
    logic [127:0] values[0:2097151],outputs[0:4095];
    integer count,total_tokens,case_index,base=0,length,flags,p_index,v_index,out_index,cycles=0;
    logic active=0,p_fire=0,v_fire=0,stalled=0;
    logic [128:0] held;
    logic [31:0] rng=32'h128beef;
    always @(negedge clk) begin
        if (active && resetn) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<9;
            if (!p_valid || p_fire) begin
                p_valid=p_index<length && rng[7:4]<12;
                if (p_index<length) begin
                    p_data=probabilities[base+p_index];
                    p_last=!(flags&2) && (p_index==length-1 || ((flags&1) && p_index==1));
                end
            end
            if (!v_valid || v_fire) begin
                v_valid=v_index<length*16 && rng[11:8]<12;
                if (v_index<length*16) begin
                    v_data=values[base*16+v_index];
                    v_last=!(flags&8) && (v_index==length*16-1 || ((flags&4) && v_index==3));
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>30000000) $fatal(1,"Weighted-V timeout");
        if (active && resetn) begin
            if (stalled && (!out_valid || {out_last,out_data}!==held)) $fatal(1,"Weighted-V stalled output changed");
            stalled=out_valid&&!out_ready; held={out_last,out_data};
            p_fire=p_valid&&p_ready; v_fire=v_valid&&v_ready;
            if (p_fire) p_index++;
            if (v_fire) v_index++;
            if (out_valid&&out_ready) begin
                if (out_index>=16 || p_index!=length || v_index!=length*16 ||
                    out_data!==outputs[case_index*16+out_index] || out_last!==(out_index==15))
                    $fatal(1,"Weighted-V mismatch command %0d beat %0d got=%h expected=%h",case_index,out_index,out_data,outputs[case_index*16+out_index]);
                out_index++;
            end
        end
    end
    task automatic command(input integer n);
        @(negedge clk); #1; if (!cmd_ready) $fatal(1,"Weighted-V command not ready");
        cmd_tokens=n; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_tokens=0;
    endtask
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; p_valid=0; v_valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || cmd_ready || p_ready || v_ready || out_valid) $fatal(1,"Weighted-V reset interface invalid");
        resetn=1;
    endtask
    task automatic ones(input integer beats);
        @(negedge clk); #1; p_data=16'h3f80; p_valid=1; p_last=1;
        do @(posedge clk); while (!p_ready);
        @(negedge clk); #1; p_valid=0;
        for (integer i=0;i<beats;i++) begin
            @(negedge clk); #1; v_data={8{16'h3f80}}; v_valid=1; v_last=i==15;
            do @(posedge clk); while (!v_ready);
        end
        @(negedge clk); #1; v_valid=0;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || !$value$plusargs("TOKENS=%d",total_tokens) || count>256 || total_tokens>131072)
            $fatal(1,"Missing/oversized weighted-V vectors");
        $readmemh("commands.hex",commands,0,count-1);
        $readmemh("p.hex",probabilities,0,total_tokens-1);
        $readmemh("v.hex",values,0,total_tokens*16-1);
        $readmemh("outputs.hex",outputs,0,count*16-1);
        reset_core();
        for (case_index=0;case_index<count;case_index++) begin
            length=commands[case_index][12:0]; flags=commands[case_index][16:13];
            p_index=0; v_index=0; out_index=0; p_fire=0; v_fire=0; stalled=0;
            command(length); active=1; wait(done); @(negedge clk); #1;
            active=0; p_valid=0; v_valid=0; out_ready=0;
            if (busy || !cmd_ready || out_index!=16 || errors!==commands[case_index][19:17])
                $fatal(1,"Weighted-V completion mismatch command %0d errors=%h",case_index,errors);
            base+=length;
        end
        command(0); if (!done || busy || errors!=1 || p_ready || v_ready) $fatal(1,"Empty descriptor accepted");
        command(4097); if (!done || busy || errors!=1) $fatal(1,"Oversized descriptor accepted");
        ack=1; @(negedge clk); #1; ack=0; if (done) $fatal(1,"Weighted-V ACK failed");
        command(1); ones(4); reset_core();
        // Reset at every delay through bank pipeline drain, block merge,
        // output packing and the blocked first beat, then verify recovery.
        for (integer reset_case=0;reset_case<($test$plusargs("QUICK") ? 4 : 256);reset_case++) begin
            command(1); ones(16);
            repeat($test$plusargs("QUICK") ?
                   (reset_case==0 ? 0 : reset_case==1 ? 50 : reset_case==2 ? 140 : 220) : reset_case)
                @(negedge clk);
            reset_core();
        end
        command(1); ones(16); wait(out_valid); repeat(12) @(negedge clk); #1;
        if (done || !busy || out_data!={8{16'h3f80}} || out_last || errors) $fatal(1,"Weighted-V held output incorrect");
        reset_core(); command(1); ones(16);
        for (integer i=0;i<16;i++) begin
            wait(out_valid); @(negedge clk); #1;
            if (out_data!={8{16'h3f80}} || out_last!==(i==15) || errors) $fatal(1,"Weighted-V recovery failed");
            out_ready=1; @(negedge clk); #1; out_ready=0;
        end
        if (!done || busy || out_valid) $fatal(1,"Weighted-V did not drain");
        $display("PASS: %0d weighted-V commands, %0d tokens, %0d outputs, descriptors, stalls and reset",count,total_tokens,count*128);
        $finish;
    end
endmodule
