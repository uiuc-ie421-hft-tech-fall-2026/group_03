`timescale 1ns / 1ps
module fp32_cascade_body_ii_tb;
    logic clk=0,resetn=0,start=0,busy,done,in_valid=0,in_ready;
    logic [15:0] length=0;
    logic [31:0] in_value=0,total;
    integer cycles=0,accepted=0,flush_gap=0;
    always #5 clk=~clk;
    always @(posedge clk) if(resetn && busy) cycles<=cycles+1;
    always @(posedge clk) if(resetn && in_valid && in_ready) accepted<=accepted+1;
    fp32_cascade_sum dut(.*);
    task automatic send_chunk(input integer offset);
        in_valid=1; in_value=0;
        for(integer i=0;i<512;i++) begin
            #1;
            if(in_ready!==1) $fatal(1,"BODY INPUT bubble at accepted beat %0d",offset+i);
            @(negedge clk);
        end
        in_valid=0;
    endtask
    initial begin
        repeat(3) @(negedge clk); resetn=1;
        length=1024; start=1;
        @(negedge clk); start=0;
        send_chunk(0);
        #1; if(in_ready!==0) $fatal(1,"accepted past first flush boundary");
        while(!in_ready) begin flush_gap++; @(negedge clk); end
        send_chunk(512);
        wait(done); @(negedge clk);
        if(busy || total!==32'd0 || accepted!=1024 || flush_gap<6)
            $fatal(1,"drain/flush/result mismatch: accepted=%0d gap=%0d total=%h",accepted,flush_gap,total);
        $display("PASS: two 512-beat BODY chunks, II=1; accepted=%0d cycles=%0d flush_gap=%0d",
                 accepted,cycles,flush_gap);
        $finish;
    end
    initial begin #1000000; $fatal(1,"BODY II watchdog"); end
endmodule
