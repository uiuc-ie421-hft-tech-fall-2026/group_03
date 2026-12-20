`timescale 1ns / 1ps
module softmax_row_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [12:0] cmd_length=0;
    logic [2:0] errors;
    logic [15:0] in_score=0,out_probability;
    logic in_valid=0,in_last=0,in_ready,out_valid,out_last,out_ready=0;
    softmax_row_engine dut(.*);
    logic [17:0] commands[0:255];
    logic [15:0] inputs[0:262143],outputs[0:262143];
    integer count,elements,case_index,base=0,length,flags,source_index,result_index,cycles=0;
    logic active=0,source_fire=0,stalled=0;
    logic [16:0] held;
    logic [31:0] rng=32'h50f7abc;
    always @(negedge clk) begin
        if (active && resetn) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<9;
            if (!in_valid || source_fire) begin
                in_valid=source_index<length && rng[7:4]<12;
                if (source_index<length) begin
                    in_score=inputs[base+source_index];
                    in_last=!(flags&2) && (source_index==length-1 || ((flags&1) && source_index==3));
                end
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>30000000) $fatal(1,"Softmax timeout");
        if (active && resetn) begin
            if (stalled && (!out_valid || {out_last,out_probability}!==held))
                $fatal(1,"Softmax output changed under stall");
            stalled=out_valid&&!out_ready; held={out_last,out_probability};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (busy && cmd_ready) $fatal(1,"Softmax command accepted while busy");
            if (out_valid&&out_ready) begin
                if (source_index!=length || result_index>=length ||
                    out_probability!==outputs[base+result_index] || out_last!==(result_index==length-1))
                    $fatal(1,"Softmax mismatch row %0d element %0d got=%h expected=%h last=%b",
                        case_index,result_index,out_probability,outputs[base+result_index],out_last);
                result_index++;
            end
        end
    end
    task automatic command(input integer n);
        @(negedge clk); #1;
        if (!cmd_ready) $fatal(1,"Softmax command not ready");
        cmd_length=n; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_length=0;
    endtask
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; in_valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || cmd_ready || in_ready || out_valid) $fatal(1,"Softmax reset interface invalid");
        resetn=1;
    endtask
    task automatic ones(input integer n);
        for (integer i=0;i<n;i++) begin
            @(negedge clk); #1; in_valid=1; in_score=16'h3f80; in_last=i==n-1;
            do @(posedge clk); while (!in_ready);
        end
        @(negedge clk); #1; in_valid=0;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || !$value$plusargs("ELEMENTS=%d",elements) ||
            count>256 || elements>262144) $fatal(1,"Missing/oversized softmax vectors");
        $readmemh("commands.hex",commands,0,count-1);
        $readmemh("inputs.hex",inputs,0,elements-1);
        $readmemh("outputs.hex",outputs,0,elements-1);
        reset_core();
        for (case_index=0;case_index<count;case_index++) begin
            length=commands[case_index][12:0]; flags=commands[case_index][14:13];
            source_index=0; result_index=0; source_fire=0; stalled=0;
            command(length); active=1;
            wait(done); @(negedge clk); #1; active=0; in_valid=0; out_ready=0;
            if (busy || !cmd_ready || source_index!=length || result_index!=length ||
                errors!==commands[case_index][17:15]) $fatal(1,"Softmax completion mismatch row %0d errors=%h",case_index,errors);
            base+=length;
        end
        for (integer i=0;i<3;i++) begin
            command(i==0 ? 0 : i==1 ? 4097 : 8191);
            if (!done || busy || errors!=1 || in_ready || out_valid) $fatal(1,"Invalid softmax descriptor accepted");
        end
        ack=1; @(negedge clk); #1; ack=0;
        if (done) $fatal(1,"Softmax ACK failed");
        command(17); ones(4); reset_core();
        command(3); ones(3); wait(!dut.exp_ready); reset_core();
        command(3); ones(3); wait(!dut.divide_ready); repeat(3) @(negedge clk); reset_core();
        command(3); ones(3); wait(out_valid); repeat(12) @(negedge clk); #1;
        if (done || !busy || out_probability!=16'h3eab || out_last || errors)
            $fatal(1,"Blocked softmax output incorrect");
        reset_core(); command(3); ones(3);
        for (integer i=0;i<3;i++) begin
            wait(out_valid); @(negedge clk); #1;
            if (out_probability!=16'h3eab || out_last!==(i==2) || errors) $fatal(1,"Softmax recovery mismatch");
            out_ready=1; @(negedge clk); #1; out_ready=0;
        end
        if (!done || busy || out_valid) $fatal(1,"Softmax did not drain");
        $display("PASS: %0d softmax rows, %0d probabilities, invalid descriptors, stalls and reset",count,elements);
        $finish;
    end
endmodule
