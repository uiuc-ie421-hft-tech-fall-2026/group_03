`timescale 1ns / 1ps
module lm_head_round_tb;
    logic clk=0, resetn=0, in_valid=0, in_ready, out_valid, out_ready=0;
    logic signed [314:0] in_sum=0;
    logic [15:0] out_value;
    lm_head_round dut(.*);
    always #5 clk=~clk;
    logic [314:0] sums [0:19999];
    logic [15:0] expected [0:19999];
    logic [31:0] rng=32'h128256;
    integer count, fd, parsed, sent=0, received=0, cycles=0;
    logic held=0, fired;
    logic [15:0] held_value;
    initial begin
        fd=$fopen("vectors.txt","r");
        if (!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",count);
        if (parsed!=1 || count>20000) $fatal(1,"bad count");
        for(integer i=0;i<count;i=i+1) begin
            parsed=$fscanf(fd,"%h %h",sums[i],expected[i]);
            if (parsed!=2) $fatal(1,"bad vector");
        end
        $fclose(fd);
        repeat(3) @(negedge clk);
        resetn=1;
        // Cancel an input while it is inside the pipeline.
        in_sum=315'd1; in_valid=1;
        @(negedge clk); in_valid=0; resetn=0;
        @(negedge clk); resetn=1;
        while (received<count) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[2:0]!=0 && cycles%71>12;
            if (!in_valid) begin
                in_valid=sent<count && rng[4:3]!=0;
                if (sent<count) in_sum=sums[sent];
            end
            @(posedge clk);
            if (held && (!out_valid || out_value!==held_value)) $fatal(1,"stalled output changed");
            held=out_valid && !out_ready; held_value=out_value;
            fired=in_valid && in_ready;
            if (fired) sent=sent+1;
            if (out_valid && out_ready) begin
                if (received>=sent || out_value!==expected[received])
                    $fatal(1,"round %d actual %h expected %h",received,out_value,expected[received]);
                received=received+1;
            end
            cycles=cycles+1;
            @(negedge clk);
            // An accepted input must not be replayed if ready changes now.
            if (fired) in_valid=0;
        end
        in_valid=0; out_ready=1;
        repeat(5) begin @(posedge clk); if(out_valid) $fatal(1,"extra output"); @(negedge clk); end
        $display("PASS: %0d exact LM-head rounding cases",received); $finish;
    end
    initial begin #10000000; $fatal(1,"watchdog"); end
endmodule
