`timescale 1ns / 1ps

module round_prepare_equiv_tb;
    bitnet_fp32_pkg::fp32_round_leading_t candidate_input;
    bitnet_fp32_baseline_pkg::fp32_round_leading_t baseline_input;
    bitnet_fp32_pkg::fp32_round_input_t candidate_output;
    bitnet_fp32_baseline_pkg::fp32_round_input_t baseline_output;
    bitnet_fp32_pkg::fp32_partial_t partial;
    integer count = 0;

    task automatic compare_outputs;
        begin
            baseline_input = candidate_input;
            candidate_output = bitnet_fp32_pkg::fp32_finish_prepare_round(candidate_input);
            baseline_output = bitnet_fp32_baseline_pkg::fp32_finish_prepare_round(baseline_input);
            if (candidate_output !== baseline_output) begin
                $error("round preparation mismatch input=%h candidate=%h baseline=%h",
                       candidate_input, candidate_output, baseline_output);
                $fatal(1);
            end
            count = count + 1;
        end
    endtask

    initial begin
        // Include invalid classifier combinations so the function is checked
        // across its complete input width, including special and signed zero.
        for (integer w = -2048; w <= 2047; w = w + 1) begin
            for (integer l = 0; l < 64; l = l + 1) begin
                for (integer flags = 0; flags < 8; flags = flags + 1) begin
                    candidate_input.partial.special = flags[0];
                    candidate_input.partial.sign = flags[1];
                    candidate_input.zero = flags[2];
                    candidate_input.partial.value = 32'(w * 131071 + l * 257 + flags);
                    candidate_input.partial.exponent = 12'(w);
                    candidate_input.partial.significand = 52'(64'hc35d_918a_47e2_9b51
                                                       ^ (64'(w) << 17) ^ (64'(l) << 4) ^ flags);
                    candidate_input.leading = 6'(l);
                    compare_outputs();
                end
            end
        end

        // Real classifier outputs exercise all 52 possible leading positions.
        for (integer l = 0; l < 52; l = l + 1) begin
            partial = '0;
            partial.significand = 52'd1 << l;
            partial.exponent = 12'(l - 26);
            candidate_input = bitnet_fp32_pkg::fp32_classify_round(partial);
            compare_outputs();
        end
        $display("PASS: %0d exact packed-vector comparisons", count);
        $finish;
    end
endmodule
