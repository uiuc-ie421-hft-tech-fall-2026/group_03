`timescale 1ns/1ps
module axi_bandwidth_monitor_tb;
    logic clk=0, resetn=0, start=0, active=0;
    logic [3:0] arvalid=0, arready=0, rvalid=0, rready=0, rlast=0, wvalid=0, wready=0;
    wire [31:0] cycles;
    wire overflow, invalid;
    wire [31:0] read_beats [0:3], write_beats [0:3], read_backpressure [0:3];
    wire [31:0] memory_wait [0:3], ar_stall [0:3];

    axi_bandwidth_monitor dut (.*);

    task automatic tick;
        #1 clk=1;
        #1 clk=0;
    endtask
    task automatic check(input logic condition, input string message);
        if (!condition) $fatal(1, "%s", message);
    endtask
    initial begin
        tick(); resetn=1;
        // A coincident start/active and apparent traffic must clear, not count.
        start=1; active=1; arvalid=4'b0001; arready=4'b0001;
        wvalid=4'b0100; wready=4'b0100; tick();
        start=0; arvalid=4'b1011; arready=4'b0011; tick();
        check(cycles==0 && read_beats[0]==0 && write_beats[2]==0 &&
              dut.outstanding[0]==0, "start and active overlap must clear");
        arvalid=0; arready=0; wvalid=0; wready=0;
        rvalid=4'b0011; rready=4'b0001; rlast=0; tick();
        check(cycles==1 && write_beats[2]==1 && ar_stall[3]==1 &&
              dut.outstanding[0]==1, "first active edge must be counted");
        rvalid=4'b0001; rready=4'b0001; rlast=4'b0001;
        arvalid=4'b0001; arready=4'b0001; tick();
        arvalid=0; arready=0; rvalid=0; rlast=0; tick();
        check(dut.outstanding[0]==1 && !invalid, "paired burst handshakes");
        rvalid=4'b0011; rready=4'b0011; rlast=4'b0011; tick();
        active=0; rvalid=0; rready=0; rlast=0; tick();
        check(cycles==5, "last active edge must be counted after one-clock delay");
        check(read_beats[0]==3 && read_beats[1]==1, "accepted read beats");
        check(write_beats[2]==1 && read_backpressure[1]==1, "write/backpressure");
        check(memory_wait[0]==1 && memory_wait[1]==2, "pending no-data cycles");
        check(ar_stall[3]==1 && !invalid && !overflow, "AR stall and flags");
        tick(); tick();
        check(cycles==5 && read_beats[0]==3 && !invalid, "frozen after drain");

        start=1; tick(); start=0; tick();
        check(cycles==0 && read_beats[0]==0 && memory_wait[1]==0, "next command clears");
        active=1; arvalid=4'b0001; arready=4'b0001; tick();
        arvalid=0; arready=0;
        // Accelerate the 32-bit counter boundary without 2^32 clocks.
        dut.cycles=32'hffffffff; dut.read_beats[0]=32'hffffffff;
        rvalid=4'b0001; rready=4'b0001; rlast=4'b0001; tick();
        active=0; rvalid=0; rready=0; rlast=0; tick(); tick();
        check(overflow && cycles==32'hffffffff && read_beats[0]==32'hffffffff && !invalid,
              "saturating counters, last read beat, and valid drain");

        start=1; tick(); start=0; tick();
        check(!overflow && !invalid, "flags clear on delayed start");
        active=1; rvalid=4'b0001; rready=0; rlast=4'b0001; tick();
        active=0; rvalid=0; rlast=0; tick();
        check(invalid, "orphan RVALID is invalid even while stalled");

        start=1; tick(); start=0; tick();
        active=1; arvalid=4'b0001; arready=4'b0001;
        rvalid=4'b0001; rready=4'b0001; rlast=4'b0001; tick();
        rvalid=0; rlast=0; tick();
        check(dut.outstanding[0]==0 && !invalid,
              "paired AR/RLAST at zero must not underflow");
        dut.outstanding[0]=8'hfe; arvalid=0; tick();
        check(dut.outstanding[0]==8'hff && !overflow && !invalid,
              "254 to 255 bursts must not overflow");
        arvalid=4'b0001; rvalid=4'b0001; rlast=4'b0001; tick();
        rvalid=0; rlast=0; tick();
        check(dut.outstanding[0]==8'hff && !overflow && !invalid,
              "paired AR/RLAST at 255 must not overflow");
        arvalid=0; tick();
        check(dut.outstanding[0]==8'hff && overflow && invalid,
              "256th outstanding burst must saturate and flag overflow");

        start=1; active=0; arvalid=0; tick(); start=0; tick();
        active=1; arvalid=4'b0001; tick();
        active=0; arvalid=0; tick();
        check(!invalid && dut.outstanding[0]==1, "drain check waits for delayed close");
        tick();
        check(invalid, "undrained burst flagged after sampled close");
        $display("axi_bandwidth_monitor PASS");
        $finish;
    end
endmodule
