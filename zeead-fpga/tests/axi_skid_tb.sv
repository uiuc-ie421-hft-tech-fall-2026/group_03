`timescale 1ns / 1ps
// Random-stall check of axi_skid: every word arrives once, in order, and with
// both sides always ready it moves one word per cycle.
module axi_skid_tb;
    logic clk = 0, resetn = 0;
    always #5 clk = ~clk;
    logic in_valid, in_ready, out_valid, out_ready;
    logic [31:0] in_data, out_data;
    axi_skid #(.W(32)) dut (.*);
    integer sent, got, errors, cycles, phase;
    always_ff @(posedge clk) begin
        if (!resetn) begin sent <= 0; got <= 0; errors <= 0; end
        else begin
            if (in_valid && in_ready) sent <= sent + 1;
            if (out_valid && out_ready) begin
                if (out_data !== got) begin
                    errors <= errors + 1;
                    $display("MISMATCH got %0d expected %0d", out_data, got);
                end
                got <= got + 1;
            end
        end
    end
    always_comb in_data = sent;
    initial begin
        in_valid = 0; out_ready = 0;
        repeat (3) @(posedge clk);
        resetn = 1;
        // Phase 1: random valid and ready.
        for (cycles = 0; cycles < 20000; cycles++) begin
            @(negedge clk);
            in_valid = ($urandom % 4) != 0 && sent < 15000;
            out_ready = ($urandom % 3) != 0;
        end
        @(negedge clk); in_valid = 0; out_ready = 1;
        repeat (4) @(posedge clk);
        if (got != sent) begin $display("LOST: sent %0d got %0d", sent, got); end
        // Phase 2: both always ready, expect one word per cycle after fill.
        phase = got;
        @(negedge clk); in_valid = 1; out_ready = 1;
        repeat (1000) @(posedge clk);
        @(negedge clk); in_valid = 0;
        repeat (4) @(posedge clk);
        if (got - phase < 999) begin $display("THROUGHPUT: %0d words in 1000 cycles", got - phase); end
        if (errors == 0 && got == sent && got - phase >= 999) $display("PASS: axi_skid %0d words in order, full rate", got);
        else $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
