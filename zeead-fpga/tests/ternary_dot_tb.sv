`timescale 1ns / 1ps
module ternary_dot_tb;
    logic clk = 0;
    always #5 clk = ~clk;
    logic resetn = 0;
    logic in_valid = 0, in_ready, in_last = 0;
    logic [127:0] in_activations = 0;
    logic [31:0] in_weights = 0;
    logic out_valid, out_ready = 0, out_error;
    logic signed [31:0] out_sum;
    ternary_dot dut(.*);

    logic [160:0] beats [0:65535];
    logic [32:0] expected [0:1023];
    integer beat_count, packet_count;
    integer sent = 0, received = 0, cycles = 0;
    logic [31:0] random_state = 32'h12345678;
    logic stalled = 0;
    logic input_accepted = 0;
    logic [32:0] held_result;

    initial begin
        if (!$value$plusargs("BEATS=%d", beat_count) ||
            !$value$plusargs("PACKETS=%d", packet_count))
            $fatal(1, "Missing vector counts");
        if (beat_count > 65536 || packet_count > 1024)
            $fatal(1, "Vector capacity exceeded");
        $readmemh("dot_beats.hex", beats, 0, beat_count-1);
        $readmemh("dot_expected.hex", expected, 0, packet_count-1);
        repeat (3) @(negedge clk);
        resetn = 1;
        // Discard a nonzero partial packet by reset before running vectors.
        in_valid = 1;
        in_activations = {16{8'd127}};
        in_weights = {16{2'd2}};
        @(negedge clk);
        resetn = 0;
        in_valid = 0;
        @(negedge clk);
        if (out_valid || in_ready) $fatal(1, "Reset handshake violation");
        resetn = 1;
        while (received < packet_count) begin
            random_state = {random_state[30:0], random_state[31] ^ random_state[21] ^
                            random_state[1] ^ random_state[0]};
            out_ready = random_state[3:0] < 5; // sustained downstream backpressure
            if (!in_valid || input_accepted) begin
                in_valid = sent < beat_count && random_state[7:4] < 12;
                if (sent < beat_count)
                    {in_last, in_weights, in_activations} = beats[sent];
            end
            @(posedge clk);
            if (stalled && (!out_valid || {out_error, out_sum} !== held_result))
                $fatal(1, "Output changed under backpressure");
            stalled = out_valid && !out_ready;
            held_result = {out_error, out_sum};
            input_accepted = in_valid && in_ready;
            if (input_accepted) sent = sent + 1;
            if (out_valid && out_ready) begin
                if ({out_error, out_sum} !== expected[received])
                    $fatal(1, "Packet %0d: got %h expected %h", received,
                           {out_error, out_sum}, expected[received]);
                received = received + 1;
            end
            cycles = cycles + 1;
            if (cycles > 200000) $fatal(1, "Simulation timeout");
            @(negedge clk);
        end
        in_valid = 0;
        repeat (3) @(negedge clk);
        if (out_valid || sent != beat_count) $fatal(1, "Extra output or lost input");
        // Reset must also discard a completed result blocked by the consumer.
        out_ready = 0;
        in_valid = 1;
        in_last = 1;
        @(negedge clk);
        in_valid = 0;
        // Completion latency may grow when reduction levels are pipelined.
        // Bound the wait while retaining the pending-result reset check.
        for (integer wait_cycles=0; wait_cycles<32 && !out_valid; wait_cycles++)
            @(negedge clk);
        if (!out_valid) $fatal(1, "Missing result before reset test");
        resetn = 0;
        @(negedge clk);
        if (out_valid) $fatal(1, "Reset failed to clear pending result");
        // Flush work at every age, including a filled, blocked pipeline.
        // Checking a fresh exact packet after each reset detects stale data or
        // packet-error metadata leaking from any elastic reduction stage.
        for (integer age=0; age<16; age++) begin
            resetn = 1;
            out_ready = 0;
            in_valid = 1;
            in_last = 1;
            in_activations = {16{8'd127}};
            in_weights = {16{2'd3}}; // poison every queued packet
            repeat (age+1) @(negedge clk);
            resetn = 0;
            in_valid = 0;
            @(negedge clk);
            if (out_valid || in_ready) $fatal(1, "Flush handshake age %0d", age);
            resetn = 1;
            out_ready = 1;
            repeat (20) begin
                @(negedge clk);
                if (out_valid) $fatal(1, "Stale output after flush age %0d", age);
            end
            out_ready = 0;
            in_valid = 1;
            in_activations = {16{8'd7}};
            in_weights = {16{2'd2}};
            @(negedge clk);
            in_valid = 0;
            for (integer delay_cycles=0; delay_cycles<32 && !out_valid; delay_cycles++)
                @(negedge clk);
            if (!out_valid || out_error || out_sum !== 32'sd112)
                $fatal(1, "Fresh packet corrupted after flush age %0d", age);
            out_ready = 1;
            @(negedge clk);
            resetn = 0;
            @(negedge clk);
        end
        $display("PASS: 16 pipeline-age resets and fresh-packet recovery");
        $display("PASS: %0d packets, %0d beats, %0d cycles", received, sent, cycles);
        $finish;
    end
endmodule
