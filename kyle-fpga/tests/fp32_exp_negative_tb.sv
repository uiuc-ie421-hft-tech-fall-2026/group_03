`timescale 1ns / 1ps
module fp32_exp_negative_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0,out_error;
    logic [31:0] in_value=0,out_value;
    fp32_exp_negative dut(.*);
    logic [64:0] vectors[0:249999];
    integer count,source_index=0,result_index=0,cycles=0;
    logic active=1,source_fire=0,stalled=0;
    logic [32:0] held;
    logic [31:0] rng=32'h1448abc;
    time accepted_time;
    always @(negedge clk) begin
        if (active && resetn) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<10;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count && rng[7:4]<12;
                if (source_index<count) in_value=vectors[source_index][31:0];
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        // Thirteen dependent FMAs per regular input; include the extra
        // normalization cycle and randomized handshakes in the suite budget.
        if (cycles>count*128+20000) $fatal(1,"Exp timeout after %0d/%0d results",result_index,count);
        if (active && resetn) begin
            if (stalled && (!out_valid || {out_error,out_value}!==held))
                $fatal(1,"Exp output changed under stall");
            stalled=out_valid&&!out_ready; held={out_error,out_value};
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (result_index>=source_index || {out_error,out_value}!==vectors[result_index][64:32])
                    $fatal(1,"Exp mismatch case %0d input=%h got=%h expected=%h",result_index,
                        vectors[result_index][31:0],{out_error,out_value},vectors[result_index][64:32]);
                result_index++;
            end
        end
    end
    task automatic reset_core;
        @(negedge clk); #1; resetn=0; in_valid=0; out_ready=0;
        repeat(3) @(negedge clk); #1;
        if (in_ready || out_valid) $fatal(1,"Exp reset interface active");
        resetn=1;
    endtask
    task automatic send(input logic [31:0] value);
        @(negedge clk); #1; in_valid=1; in_value=value;
        do @(posedge clk); while (!in_ready);
        accepted_time=$time;
        @(negedge clk); #1; in_valid=0;
    endtask
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count>250000) $fatal(1,"Missing/oversized exp vectors");
        $readmemh("vectors.hex",vectors,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1; active=0; in_valid=0; out_ready=0;
        // Abort throughout the fused-operation sequence and check nested reset.
        for (integer delay_cycles=0;delay_cycles<100;delay_cycles++) begin
            send(32'hbf800000); repeat(delay_cycles) @(negedge clk); reset_core();
            repeat(5) @(negedge clk);
            if (out_valid || !in_ready) $fatal(1,"Exp stale result after active reset");
        end
        send(0); wait(out_valid); repeat(12) @(negedge clk); #1;
        if (out_value!=32'h3f800000 || out_error || in_ready) $fatal(1,"Exp held result incorrect");
        reset_core(); send(32'hbf800000); wait(out_valid); @(negedge clk); #1;
        $display("LATENCY: exp(-1) input to held-result check %0d ns",$time-accepted_time);
        if (out_value!=32'h3ebc5ab2 || out_error) $fatal(1,"Exp reset recovery incorrect");
        out_ready=1; @(negedge clk); #1;
        if (out_valid) $fatal(1,"Exp output did not drain");
        $display("PASS: %0d exponentials, stalls, exceptional values and reset",count);
        $finish;
    end
endmodule
