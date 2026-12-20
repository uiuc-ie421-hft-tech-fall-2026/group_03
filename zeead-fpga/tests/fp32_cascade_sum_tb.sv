`timescale 1ns / 1ps
module fp32_cascade_sum_tb;
    logic clk=0, resetn=0, start=0, busy, done, in_valid=0, in_ready;
    logic [15:0] length=0;
    logic [31:0] in_value=0, total;
    fp32_cascade_sum dut(.*);
    always #5 clk=~clk;
    integer fd, count, n, parsed, cases=0, cycles=0, start_cycles;
    always @(posedge clk) if(resetn && busy) cycles<=cycles+1;
    logic [31:0] expected, value;
    logic [31:0] rng=32'h17260;
    task automatic tick;
        @(posedge clk); #1;
    endtask
    initial begin
        repeat(3) tick(); resetn=1; tick();
        // Reset must discard a partially consumed command.
        length=32; start=1; tick(); start=0;
        in_valid=1; in_value=32'h3f800000; tick(); in_valid=0;
        resetn=0; tick(); resetn=1; tick();
        if (busy || done || in_ready) $fatal(1,"reset did not cancel reduction");
        fd=$fopen("vectors.txt","r");
        if (!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",count);
        if (parsed!=1) $fatal(1,"missing case count");
        repeat(count) begin
            parsed=$fscanf(fd,"%d %h",n,expected);
            if (parsed!=2) $fatal(1,"bad header");
            length=16'(n); start=1; tick(); start=0;
            if (!busy || done) $fatal(1,"command admission failed");
            start_cycles=cycles;
            for(integer i=0;i<n;i=i+1) begin
                parsed=$fscanf(fd,"%h",value);
                if (parsed!=1) $fatal(1,"missing input");
                rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                repeat(rng[1:0]) tick();
                in_value=value; in_valid=1;
                while (!in_ready) tick();
                // Busy start must not replace the accepted command.
                start=(i==3); length=8;
                tick(); in_valid=0; start=0;
            end
            while (!done) tick();
            if (busy || total!==expected)
                $fatal(1,"case %d length %d actual %h expected %h",cases,n,total,expected);
            $display("REDUCE_CYCLES length=%0d cycles=%0d",n,cycles-start_cycles);
            repeat(3) tick();
            if (!done || total!==expected) $fatal(1,"result not held");
            cases=cases+1;
        end
        $fclose(fd);
        $display("PASS: %0d cascade reductions",cases); $finish;
    end
    initial begin #500000000; $fatal(1,"watchdog"); end
endmodule
