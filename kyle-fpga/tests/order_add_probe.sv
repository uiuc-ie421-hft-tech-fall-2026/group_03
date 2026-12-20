module order_add_probe (
    input logic clk,
    input logic [31:0] a, b,
    output bitnet_fp32_pkg::fp32_add_ordered_t ordered
);
    import bitnet_fp32_pkg::*;
    logic [31:0] registered_a, registered_b;

    always_ff @(posedge clk) begin
        registered_a <= a;
        registered_b <= b;
        ordered <= fp32_order_add(registered_a, registered_b);
    end
endmodule

module order_add_mux_probe (
    input logic clk,
    input logic [31:0] total_input [0:5],
    input logic [2:0] lane_input,
    input logic [31:0] product_input,
    output bitnet_fp32_pkg::fp32_add_ordered_t ordered
);
    import bitnet_fp32_pkg::*;
    logic [31:0] registered_total [0:5];
    logic [2:0] registered_lane;
    logic [31:0] registered_product;

    always_ff @(posedge clk) begin
        for (integer i = 0; i < 6; i = i + 1)
            registered_total[i] <= total_input[i];
        registered_lane <= lane_input;
        registered_product <= product_input;
        ordered <= fp32_order_add(registered_total[registered_lane], registered_product);
    end
endmodule
