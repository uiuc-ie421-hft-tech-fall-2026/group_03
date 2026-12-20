`timescale 1ns/1ps
module control_clock_tb #(parameter integer TARGET_HZ=125000000);
    logic clk_in1=0,resetn=0;
    wire clk_out1,locked;
    always #5 clk_in1=~clk_in1;
    system_clkgen_0 dut(.*);
    task check_period;
        realtime previous,delta;
        @(posedge clk_out1); previous=$realtime;
        repeat(256) begin
            @(posedge clk_out1);
            delta=$realtime-previous;
            if (!locked || delta<1.0e9/TARGET_HZ-0.01 || delta>1.0e9/TARGET_HZ+0.01)
                $fatal(1,"Wrong generated period: %f ns; target %0d Hz",delta,TARGET_HZ);
            previous=$realtime;
        end
    endtask
    initial begin
        repeat(50) @(negedge clk_in1);
        if (locked!==0) $fatal(1,"Clock locked while reset asserted");
        resetn=1; wait(locked===1); check_period();
        @(negedge clk_in1); resetn=0;
        repeat(20) @(negedge clk_in1);
        if (locked!==0) $fatal(1,"Clock lock survived reset");
        resetn=1; wait(locked===1); check_period();
        $display("PASS: generated %0d Hz, 512 checked periods, reset and relock",TARGET_HZ);
        $finish;
    end
    initial begin #200000; $fatal(1,"Clock lock timeout"); end
endmodule
