`timescale 1ns / 1ps
// Registered boundary retains and times command, AXI and completion paths.
module matvec_parallel_dma_timing #(parameter integer PORTS=2, SHARED_QUANT=0) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_activation_addr, cmd_weight_addr, cmd_result_addr,
    input logic [15:0] cmd_cols, cmd_rows,
    input logic cmd_int16,
    input logic cmd_bf16_output,
    input logic cmd_bf16_input,
    input logic signed [8:0] cmd_shift,
    input logic [15:0] cmd_weight_scale,
    input logic cmd_scale_from_ddr,
    input logic [39:0] cmd_scale_addr,
    input logic ack,
    output logic busy, done,
    output logic [8:0] errors, // invalid command, AXI read/write, core[3:0], scaling, quantization
    output logic [31:0] cycles, read_beats, write_beats, read_wait, compute_stalls,
    output logic [39:0] m_axi_araddr [PORTS],
    output logic [7:0] m_axi_arlen [PORTS],
    output logic [2:0] m_axi_arsize [PORTS],
    output logic [1:0] m_axi_arburst [PORTS],
    output logic [5:0] m_axi_arid [PORTS],
    output logic [3:0] m_axi_arcache [PORTS],
    output logic [2:0] m_axi_arprot [PORTS],
    output logic m_axi_arlock [PORTS],
    output logic [3:0] m_axi_arqos [PORTS],
    output logic m_axi_arvalid [PORTS],
    input logic m_axi_arready [PORTS],
    input logic [127:0] m_axi_rdata [PORTS],
    input logic [1:0] m_axi_rresp [PORTS],
    input logic [5:0] m_axi_rid [PORTS],
    input logic m_axi_rlast [PORTS], m_axi_rvalid [PORTS],
    output logic m_axi_rready [PORTS],
    output logic [39:0] m_axi_awaddr [PORTS],
    output logic [7:0] m_axi_awlen [PORTS],
    output logic [2:0] m_axi_awsize [PORTS],
    output logic [1:0] m_axi_awburst [PORTS],
    output logic [5:0] m_axi_awid [PORTS],
    output logic [3:0] m_axi_awcache [PORTS],
    output logic [2:0] m_axi_awprot [PORTS],
    output logic m_axi_awlock [PORTS],
    output logic [3:0] m_axi_awqos [PORTS],
    output logic m_axi_awvalid [PORTS],
    input logic m_axi_awready [PORTS],
    output logic [127:0] m_axi_wdata [PORTS],
    output logic [15:0] m_axi_wstrb [PORTS],
    output logic m_axi_wlast [PORTS], m_axi_wvalid [PORTS],
    input logic m_axi_wready [PORTS],
    input logic [1:0] m_axi_bresp [PORTS],
    input logic [5:0] m_axi_bid [PORTS],
    input logic m_axi_bvalid [PORTS],
    output logic m_axi_bready [PORTS]
);
    logic resetn_q;
    logic cmd_valid_q;
    logic cmd_ready_d;
    logic [39:0] cmd_activation_addr_q;
    logic [39:0] cmd_weight_addr_q;
    logic [39:0] cmd_result_addr_q;
    logic [15:0] cmd_cols_q;
    logic [15:0] cmd_rows_q;
    logic cmd_int16_q;
    logic cmd_bf16_output_q;
    logic cmd_bf16_input_q;
    logic signed [8:0] cmd_shift_q;
    logic [15:0] cmd_weight_scale_q;
    logic cmd_scale_from_ddr_q;
    logic [39:0] cmd_scale_addr_q;
    logic ack_q;
    logic busy_d;
    logic done_d;
    logic [8:0] errors_d;
    logic [31:0] cycles_d;
    logic [31:0] read_beats_d;
    logic [31:0] write_beats_d;
    logic [31:0] read_wait_d;
    logic [31:0] compute_stalls_d;
    logic [39:0] m_axi_araddr_d [PORTS];
    logic [7:0] m_axi_arlen_d [PORTS];
    logic [2:0] m_axi_arsize_d [PORTS];
    logic [1:0] m_axi_arburst_d [PORTS];
    logic [5:0] m_axi_arid_d [PORTS];
    logic [3:0] m_axi_arcache_d [PORTS];
    logic [2:0] m_axi_arprot_d [PORTS];
    logic m_axi_arlock_d [PORTS];
    logic [3:0] m_axi_arqos_d [PORTS];
    logic m_axi_arvalid_d [PORTS];
    logic m_axi_arready_q [PORTS];
    logic [127:0] m_axi_rdata_q [PORTS];
    logic [1:0] m_axi_rresp_q [PORTS];
    logic [5:0] m_axi_rid_q [PORTS];
    logic m_axi_rlast_q [PORTS];
    logic m_axi_rvalid_q [PORTS];
    logic m_axi_rready_d [PORTS];
    logic [39:0] m_axi_awaddr_d [PORTS];
    logic [7:0] m_axi_awlen_d [PORTS];
    logic [2:0] m_axi_awsize_d [PORTS];
    logic [1:0] m_axi_awburst_d [PORTS];
    logic [5:0] m_axi_awid_d [PORTS];
    logic [3:0] m_axi_awcache_d [PORTS];
    logic [2:0] m_axi_awprot_d [PORTS];
    logic m_axi_awlock_d [PORTS];
    logic [3:0] m_axi_awqos_d [PORTS];
    logic m_axi_awvalid_d [PORTS];
    logic m_axi_awready_q [PORTS];
    logic [127:0] m_axi_wdata_d [PORTS];
    logic [15:0] m_axi_wstrb_d [PORTS];
    logic m_axi_wlast_d [PORTS];
    logic m_axi_wvalid_d [PORTS];
    logic m_axi_wready_q [PORTS];
    logic [1:0] m_axi_bresp_q [PORTS];
    logic [5:0] m_axi_bid_q [PORTS];
    logic m_axi_bvalid_q [PORTS];
    logic m_axi_bready_d [PORTS];
    always_ff @(posedge clk) begin
        resetn_q<=resetn;
        cmd_valid_q<=cmd_valid;
        cmd_ready<=cmd_ready_d;
        cmd_activation_addr_q<=cmd_activation_addr;
        cmd_weight_addr_q<=cmd_weight_addr;
        cmd_result_addr_q<=cmd_result_addr;
        cmd_cols_q<=cmd_cols;
        cmd_rows_q<=cmd_rows;
        cmd_int16_q<=cmd_int16;
        cmd_bf16_output_q<=cmd_bf16_output;
        cmd_bf16_input_q<=cmd_bf16_input;
        cmd_shift_q<=cmd_shift;
        cmd_weight_scale_q<=cmd_weight_scale;
        cmd_scale_from_ddr_q<=cmd_scale_from_ddr;
        cmd_scale_addr_q<=cmd_scale_addr;
        ack_q<=ack;
        busy<=busy_d;
        done<=done_d;
        errors<=errors_d;
        cycles<=cycles_d;
        read_beats<=read_beats_d;
        write_beats<=write_beats_d;
        read_wait<=read_wait_d;
        compute_stalls<=compute_stalls_d;
        m_axi_araddr<=m_axi_araddr_d;
        m_axi_arlen<=m_axi_arlen_d;
        m_axi_arsize<=m_axi_arsize_d;
        m_axi_arburst<=m_axi_arburst_d;
        m_axi_arid<=m_axi_arid_d;
        m_axi_arcache<=m_axi_arcache_d;
        m_axi_arprot<=m_axi_arprot_d;
        m_axi_arlock<=m_axi_arlock_d;
        m_axi_arqos<=m_axi_arqos_d;
        m_axi_arvalid<=m_axi_arvalid_d;
        m_axi_arready_q<=m_axi_arready;
        m_axi_rdata_q<=m_axi_rdata;
        m_axi_rresp_q<=m_axi_rresp;
        m_axi_rid_q<=m_axi_rid;
        m_axi_rlast_q<=m_axi_rlast;
        m_axi_rvalid_q<=m_axi_rvalid;
        m_axi_rready<=m_axi_rready_d;
        m_axi_awaddr<=m_axi_awaddr_d;
        m_axi_awlen<=m_axi_awlen_d;
        m_axi_awsize<=m_axi_awsize_d;
        m_axi_awburst<=m_axi_awburst_d;
        m_axi_awid<=m_axi_awid_d;
        m_axi_awcache<=m_axi_awcache_d;
        m_axi_awprot<=m_axi_awprot_d;
        m_axi_awlock<=m_axi_awlock_d;
        m_axi_awqos<=m_axi_awqos_d;
        m_axi_awvalid<=m_axi_awvalid_d;
        m_axi_awready_q<=m_axi_awready;
        m_axi_wdata<=m_axi_wdata_d;
        m_axi_wstrb<=m_axi_wstrb_d;
        m_axi_wlast<=m_axi_wlast_d;
        m_axi_wvalid<=m_axi_wvalid_d;
        m_axi_wready_q<=m_axi_wready;
        m_axi_bresp_q<=m_axi_bresp;
        m_axi_bid_q<=m_axi_bid;
        m_axi_bvalid_q<=m_axi_bvalid;
        m_axi_bready<=m_axi_bready_d;
    end
    matvec_parallel_dma #(.RADIX3(1),.PORTS(PORTS),.SHARED_QUANT(SHARED_QUANT)) dut (
        .clk(clk),
        .resetn(resetn_q),
        .cmd_valid(cmd_valid_q),
        .cmd_ready(cmd_ready_d),
        .cmd_activation_addr(cmd_activation_addr_q),
        .cmd_weight_addr(cmd_weight_addr_q),
        .cmd_result_addr(cmd_result_addr_q),
        .cmd_cols(cmd_cols_q),
        .cmd_rows(cmd_rows_q),
        .cmd_int16(cmd_int16_q),
        .cmd_bf16_output(cmd_bf16_output_q),
        .cmd_bf16_input(cmd_bf16_input_q),
        .cmd_shift(cmd_shift_q),
        .cmd_weight_scale(cmd_weight_scale_q),
        .cmd_scale_from_ddr(cmd_scale_from_ddr_q),
        .cmd_scale_addr(cmd_scale_addr_q),
        .ack(ack_q),
        .busy(busy_d),
        .done(done_d),
        .errors(errors_d),
        .cycles(cycles_d),
        .read_beats(read_beats_d),
        .write_beats(write_beats_d),
        .read_wait(read_wait_d),
        .compute_stalls(compute_stalls_d),
        .m_axi_araddr(m_axi_araddr_d),
        .m_axi_arlen(m_axi_arlen_d),
        .m_axi_arsize(m_axi_arsize_d),
        .m_axi_arburst(m_axi_arburst_d),
        .m_axi_arid(m_axi_arid_d),
        .m_axi_arcache(m_axi_arcache_d),
        .m_axi_arprot(m_axi_arprot_d),
        .m_axi_arlock(m_axi_arlock_d),
        .m_axi_arqos(m_axi_arqos_d),
        .m_axi_arvalid(m_axi_arvalid_d),
        .m_axi_arready(m_axi_arready_q),
        .m_axi_rdata(m_axi_rdata_q),
        .m_axi_rresp(m_axi_rresp_q),
        .m_axi_rid(m_axi_rid_q),
        .m_axi_rlast(m_axi_rlast_q),
        .m_axi_rvalid(m_axi_rvalid_q),
        .m_axi_rready(m_axi_rready_d),
        .m_axi_awaddr(m_axi_awaddr_d),
        .m_axi_awlen(m_axi_awlen_d),
        .m_axi_awsize(m_axi_awsize_d),
        .m_axi_awburst(m_axi_awburst_d),
        .m_axi_awid(m_axi_awid_d),
        .m_axi_awcache(m_axi_awcache_d),
        .m_axi_awprot(m_axi_awprot_d),
        .m_axi_awlock(m_axi_awlock_d),
        .m_axi_awqos(m_axi_awqos_d),
        .m_axi_awvalid(m_axi_awvalid_d),
        .m_axi_awready(m_axi_awready_q),
        .m_axi_wdata(m_axi_wdata_d),
        .m_axi_wstrb(m_axi_wstrb_d),
        .m_axi_wlast(m_axi_wlast_d),
        .m_axi_wvalid(m_axi_wvalid_d),
        .m_axi_wready(m_axi_wready_q),
        .m_axi_bresp(m_axi_bresp_q),
        .m_axi_bid(m_axi_bid_q),
        .m_axi_bvalid(m_axi_bvalid_q),
        .m_axi_bready(m_axi_bready_d)
    );
endmodule
