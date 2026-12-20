`timescale 1ns / 1ps

module order_add_equiv_tb;
    logic [31:0] a, b;
    bitnet_fp32_pkg::fp32_add_ordered_t candidate;
    bitnet_fp32_baseline_pkg::fp32_add_ordered_t baseline;
    logic [31:0] random_state = 32'h5eed_cafe;
    integer count = 0;

    task automatic compare_outputs;
        begin
            candidate = bitnet_fp32_pkg::fp32_order_add(a, b);
            baseline = bitnet_fp32_baseline_pkg::fp32_order_add(a, b);
            if (candidate !== baseline) begin
                $error("order add mismatch a=%h b=%h candidate=%h baseline=%h",
                       a, b, candidate, baseline);
                $fatal(1);
            end
            count = count + 1;
        end
    endtask

    initial begin
        // Every exponent pair includes zero/subnormal and infinity/NaN
        // encodings. Fraction patterns cover both magnitude orders and ties.
        for (integer ea = 0; ea < 256; ea = ea + 1) begin
            for (integer eb = 0; eb < 256; eb = eb + 1) begin
                for (integer signs = 0; signs < 4; signs = signs + 1) begin
                    for (integer fractions = 0; fractions < 4; fractions = fractions + 1) begin
                        case (fractions)
                            0: begin a[22:0] = 23'd0; b[22:0] = 23'd0; end
                            1: begin a[22:0] = 23'h7fffff; b[22:0] = 23'd0; end
                            2: begin a[22:0] = 23'd0; b[22:0] = 23'h7fffff; end
                            3: begin a[22:0] = 23'h345678; b[22:0] = 23'h345678; end
                        endcase
                        a[31:23] = {signs[0], 8'(ea)};
                        b[31:23] = {signs[1], 8'(eb)};
                        compare_outputs();
                    end
                end
            end
        end
        for (integer i = 0; i < 4096; i = i + 1) begin
            random_state = {random_state[30:0], random_state[31] ^ random_state[21]
                                                   ^ random_state[1] ^ random_state[0]};
            a = random_state;
            random_state = {random_state[30:0], random_state[31] ^ random_state[21]
                                                   ^ random_state[1] ^ random_state[0]};
            b = random_state;
            compare_outputs();
        end
        $display("PASS: %0d exact ordered-vector comparisons", count);
        $finish;
    end
endmodule
