`timescale 1ns / 1ps
module lm_head_dot_tb;
    logic clk=0, resetn=0, cmd_valid=0, cmd_ready, ack=0, busy, done;
    logic [15:0] cmd_length=0, result;
    logic [2:0] errors;
    logic [127:0] in_hidden=0,in_weight=0;
    logic in_valid=0,in_last=0,in_ready;
    lm_head_dot dut(.*);
    always #5 clk=~clk;
    integer fd,count,n,expected_errors,corrupt,parsed,commands=0,cycles=0,start_cycle,fast_cycles=0;
    logic [15:0] expected;
    logic [31:0] rng=32'h2560;
    always @(posedge clk) cycles<=cycles+1;
    task automatic tick;
        @(posedge clk); #1;
    endtask
    initial begin
        repeat(3) tick(); resetn=1; tick();
        cmd_length=32; cmd_valid=1; tick(); cmd_valid=0;
        in_valid=1; tick(); in_valid=0; resetn=0; tick(); resetn=1; tick();
        if(busy || done || in_ready) $fatal(1,"active reset failed");
        fd=$fopen("vectors.txt","r");
        if(!fd) $fatal(1,"missing vectors");
        parsed=$fscanf(fd,"%d",count);
        if(parsed!=1) $fatal(1,"missing count");
        repeat(count) begin
            parsed=$fscanf(fd,"%d %d %h %d",n,expected_errors,expected,corrupt);
            if(parsed!=4 || !cmd_ready) $fatal(1,"bad command");
            cmd_length=16'(n); cmd_valid=1; start_cycle=cycles; tick(); cmd_valid=0;
            if(!(expected_errors&1)) begin
                for(integer i=0;i<n/8;i=i+1) begin
                    rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                    if(commands%2) repeat(rng[1:0]) tick();
                    parsed=$fscanf(fd,"%h %h",in_hidden,in_weight);
                    if(parsed!=2 || !in_ready) $fatal(1,"input throughput or fixture failure");
                    in_last=(i==n/8-1) ^ (corrupt!=0 && i==0);
                    in_valid=1; cmd_length=8;
                    cmd_valid=(i==1); ack=(i==2); // both ignored while busy
                    tick(); in_valid=0; cmd_valid=0; ack=0;
                end
            end
            while(!done) tick();
            if(busy || result!==expected || errors!==3'(expected_errors))
                $fatal(1,"case %d length %d result %h expected %h errors %d expected %d",
                       commands,n,result,expected,errors,expected_errors);
            if(n==2560 && commands%2==0 && expected_errors==0) begin
                if(fast_cycles!=0 && fast_cycles!=cycles-start_cycle) $fatal(1,"variable no-stall latency");
                fast_cycles=cycles-start_cycle;
            end
            repeat(3) tick();
            if(!done || result!==expected) $fatal(1,"completion not held");
            if(commands%2) begin ack=1; tick(); ack=0; if(done) $fatal(1,"idle ACK failed"); end
            commands=commands+1;
        end
        $fclose(fd);
        $display("PASS: %0d exact LM-head dots; no-stall 2560-element command %0d cycles",commands,fast_cycles);
        $finish;
    end
    initial begin #100000000; $fatal(1,"watchdog"); end
endmodule
