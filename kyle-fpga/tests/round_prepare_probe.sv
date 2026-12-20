module round_prepare_probe (
    input logic clk,
    input bitnet_fp32_pkg::fp32_round_leading_t classified,
    output bitnet_fp32_pkg::fp32_round_input_t prepared
);
    import bitnet_fp32_pkg::*;
    fp32_round_leading_t registered_classified;

    always_ff @(posedge clk) begin
        registered_classified <= classified;
        prepared <= fp32_finish_prepare_round(registered_classified);
    end
endmodule

module round_prepare_full_probe (
    input logic clk,
    input bitnet_fp32_pkg::fp32_partial_t partial,
    output bitnet_fp32_pkg::fp32_round_input_t prepared
);
    import bitnet_fp32_pkg::*;
    fp32_partial_t registered_partial;

    always_ff @(posedge clk) begin
        registered_partial <= partial;
        prepared <= fp32_prepare_round(registered_partial);
    end
endmodule
