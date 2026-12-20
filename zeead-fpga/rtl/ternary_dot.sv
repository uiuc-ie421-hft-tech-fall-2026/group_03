`timescale 1ns / 1ps
// Integer dot-product primitive. One beat contains LANES signed activations and
// LANES two-bit ternary codes (-1=0, 0=1, +1=2; 3 is an error).
// Lane zero is in the least significant bits, matching the packed DDR image.
// Packets end with in_last. The producer must keep data stable until accepted.
// An invalid code poisons the packet but is evaluated as zero; consumers must
// reject results with out_error. Reset discards any partial packet/result.
// Packet sums must fit ACC_W. The default safely covers the target's maximum
// 6912-term dot product for both int8 and int16 activation coefficients.
module ternary_dot #(
    parameter integer LANES = 16,
    parameter integer ACT_W = 8,
    parameter integer ACC_W = 32,
    // Where the ternary multiply and the first two adder levels are mapped.
    // "dsp" (default, KV260): product and reduction levels 0-1 in DSP48s,
    //   because the KV260 is LUT-bound. This is the board-validated build.
    // "lut" (U55C): everything in LUTs. SLR0 on the U55C is DSP-bound at
    //   ~20 matvec lanes with "dsp", and has LUT headroom.
    parameter string MUL_STYLE = "dsp",
    // Lanes at or above this index are promised to carry a zero weight. With
    // MUL_STYLE="lut" their products and every adder node fed only by them are
    // left out, so the saving doesn't rely on synthesis propagating constants
    // through the registered levels. "dsp" ignores it and builds every lane.
    parameter integer ACTIVE_LANES = LANES
) (
    input  logic clk,
    input  logic resetn,
    input  logic in_valid,
    output logic in_ready,
    input  logic [LANES*ACT_W-1:0] in_activations,
    input  logic [LANES*2-1:0] in_weights,
    input  logic in_last,
    output logic out_valid,
    input  logic out_ready,
    output logic signed [ACC_W-1:0] out_sum,
    output logic out_error
);
    // Every binary reduction level is registered. This prevents synthesis from
    // reassociating a wide DSP sum into a long combinational cascade.
    localparam integer SUM_W = ACT_W + 1 + $clog2(LANES);
    localparam integer LEVELS = $clog2(LANES);
    localparam PRODUCT_DSP = MUL_STYLE=="lut" ? "no" : "yes";
    localparam integer LIVE_LANES = MUL_STYLE=="lut" ? ACTIVE_LANES : LANES;
    initial if (MUL_STYLE!="dsp" && MUL_STYLE!="lut") $fatal(1,"ternary_dot MUL_STYLE must be \"dsp\" or \"lut\"");
    logic [LEVELS:0] valid_pipe, last_pipe, error_pipe, ready_pipe;
    logic signed [SUM_W-1:0] products [0:LANES-1];
    logic [LANES-1:0] bad_code;
    logic signed [SUM_W-1:0] final_sum;
    logic signed [ACC_W-1:0] accumulator;
    logic packet_error;
    wire accumulate_ready = !out_valid || out_ready;

    initial begin
        if (LANES < 1 || (LANES & (LANES-1)) != 0)
            $fatal(1, "LANES must be a power of two");
        if (ACT_W != 8 && ACT_W != 16)
            $fatal(1, "ACT_W must be 8 or 16");
        if (ACC_W < SUM_W) $fatal(1, "ACC_W too small for one beat");
        if (ACTIVE_LANES < 1 || ACTIVE_LANES > LANES) $fatal(1, "ACTIVE_LANES must be 1 to LANES");
    end
    // synthesis translate_off
    // ACTIVE_LANES is a promise made by the instantiating module; nothing here
    // can check it at elaboration. Stop the simulation if an accepted beat has
    // a nonzero weight on a lane the "lut" tree leaves out, because "lut" would
    // drop that term silently. Checked under both styles so a caller can't pass
    // with "dsp" and break with "lut".
    if (ACTIVE_LANES < LANES) begin : active_lanes_check
        always @(posedge clk) if (resetn && in_valid && in_ready)
            for (int lane=ACTIVE_LANES; lane<LANES; lane++)
                if (in_weights[lane*2 +: 2]==2'd0 || in_weights[lane*2 +: 2]==2'd2)
                    $fatal(1, "ternary_dot lane %0d is at or above ACTIVE_LANES=%0d but has a nonzero weight", lane, ACTIVE_LANES);
    end
    // synthesis translate_on
    for (genvar lane=0; lane<LANES; lane++) begin : terms
        wire signed [ACT_W-1:0] activation = in_activations[lane*ACT_W +: ACT_W];
        logic signed [1:0] factor;
        always_comb begin
            bad_code[lane] = 0;
            case (in_weights[lane*2 +: 2])
                0: factor = -2'sd1;
                1: factor = 2'sd0;
                2: factor = 2'sd1;
                default: begin factor=0; bad_code[lane]=1; end
            endcase
        end
        // The signed product includes the extra bit needed for -MIN_INT.
        // With MUL_STYLE="dsp", map this registered product to a DSP multiplier
        // instead of a wide LUT negation/zero-selection network.
        (* use_dsp=PRODUCT_DSP *) wire signed [ACT_W+1:0] product = activation * factor;
        assign products[lane] = product;
    end
    assign ready_pipe[LEVELS] = !valid_pipe[LEVELS] || accumulate_ready;
    assign in_ready = resetn && ready_pipe[0];
    for (genvar level=0; level<=LEVELS; level++) begin : reduction
        localparam integer COUNT = LANES >> level;
        // Reserve DSPs for products and the first adder level. The next
        // registered level remains exact in LUTs, freeing DSPs for HP3.
        // MUL_STYLE="lut" keeps every level in LUTs.
        localparam DSP_STYLE = MUL_STYLE=="lut" ? "no" : level<2 ? "yes" : "no";
        // With MUL_STYLE="lut" each level is declared at the width its values
        // need, so the size of the tree doesn't depend on synthesis narrowing
        // it. A product is +/-activation or zero, so it lies in
        // [-2^(ACT_W-1), 2^(ACT_W-1)] and needs ACT_W+1 bits (the extra bit is
        // for -MIN_INT). A level-n sum adds 2^n products, so it lies in
        // [-2^(ACT_W-1+n), 2^(ACT_W-1+n)] and needs ACT_W+1+n bits. The last
        // level is SUM_W wide either way. "dsp" keeps SUM_W at every level:
        // narrowing there changes the KV260 mapping (it drops to 80 DSPs).
        localparam integer LEVEL_W = MUL_STYLE=="lut" ? ACT_W + 1 + level : SUM_W;
        (* use_dsp=DSP_STYLE *) logic signed [LEVEL_W-1:0] sums [0:COUNT-1];
        // What the next level reads: the register, or zero for a node whose
        // lanes are all above LIVE_LANES (that node has no register).
        wire signed [LEVEL_W-1:0] value [0:COUNT-1];
        if (level<LEVELS) assign ready_pipe[level] = !valid_pipe[level] || ready_pipe[level+1];
        for (genvar node=0; node<COUNT; node++) begin : nodes
            if ((node<<level) >= LIVE_LANES) begin
                assign value[node] = '0;
            end else if (level==0) begin
                always_ff @(posedge clk) begin
                    if (ready_pipe[level] && resetn && in_valid)
                        sums[node] <= LEVEL_W'(products[node]);
                end
                assign value[node] = sums[node];
            end else begin
                always_ff @(posedge clk) begin
                    if (ready_pipe[level] && resetn && valid_pipe[level-1])
                        sums[node] <= reduction[level-1].value[2*node] +
                                      reduction[level-1].value[2*node+1];
                end
                assign value[node] = sums[node];
            end
        end
        if (level==LEVELS) assign final_sum = value[0];
        always_ff @(posedge clk) begin
            if (!resetn) begin
                valid_pipe[level]<=0; last_pipe[level]<=0; error_pipe[level]<=0;
            end else if (ready_pipe[level]) begin
                if (level==0) begin
                    valid_pipe[level]<=in_valid;
                    last_pipe[level]<=in_last;
                    error_pipe[level]<=|bad_code;
                end else begin
                    valid_pipe[level]<=valid_pipe[level-1];
                    last_pipe[level]<=last_pipe[level-1];
                    error_pipe[level]<=error_pipe[level-1];
                end
            end
        end
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            accumulator<='0; packet_error<=0;
            out_valid<=0; out_sum<='0; out_error<=0;
        end else begin
            if (out_valid && out_ready) out_valid<=0;
            if (valid_pipe[LEVELS] && accumulate_ready) begin
                if (last_pipe[LEVELS]) begin
                    out_sum<=accumulator+final_sum;
                    out_error<=packet_error || error_pipe[LEVELS];
                    out_valid<=1; accumulator<='0; packet_error<=0;
                end else begin
                    accumulator<=accumulator+final_sum;
                    packet_error<=packet_error || error_pipe[LEVELS];
                end
            end
        end
    end
endmodule
