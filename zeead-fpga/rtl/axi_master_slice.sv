`timescale 1ns / 1ps
// Register slice for a full AXI4 master (AR, R, AW, W, B), one axi_skid per
// channel. s_* faces the engine (bitnet_control), m_* the kernel port. Adds one
// cycle per channel each way, keeps full throughput and preserves ordering.
module axi_master_slice (
    input logic clk, resetn,
    input logic [39:0] s_araddr, input logic [7:0] s_arlen, input logic [2:0] s_arsize,
    input logic [1:0] s_arburst, input logic [5:0] s_arid, input logic [3:0] s_arcache,
    input logic [2:0] s_arprot, input logic s_arlock, input logic [3:0] s_arqos,
    input logic s_arvalid, output logic s_arready,
    output logic [127:0] s_rdata, output logic [1:0] s_rresp, output logic [5:0] s_rid,
    output logic s_rlast, output logic s_rvalid, input logic s_rready,
    input logic [39:0] s_awaddr, input logic [7:0] s_awlen, input logic [2:0] s_awsize,
    input logic [1:0] s_awburst, input logic [5:0] s_awid, input logic [3:0] s_awcache,
    input logic [2:0] s_awprot, input logic s_awlock, input logic [3:0] s_awqos,
    input logic s_awvalid, output logic s_awready,
    input logic [127:0] s_wdata, input logic [15:0] s_wstrb, input logic s_wlast,
    input logic s_wvalid, output logic s_wready,
    output logic [1:0] s_bresp, output logic [5:0] s_bid, output logic s_bvalid, input logic s_bready,
    output logic [39:0] m_araddr, output logic [7:0] m_arlen, output logic [2:0] m_arsize,
    output logic [1:0] m_arburst, output logic [5:0] m_arid, output logic [3:0] m_arcache,
    output logic [2:0] m_arprot, output logic m_arlock, output logic [3:0] m_arqos,
    output logic m_arvalid, input logic m_arready,
    input logic [127:0] m_rdata, input logic [1:0] m_rresp, input logic [5:0] m_rid,
    input logic m_rlast, input logic m_rvalid, output logic m_rready,
    output logic [39:0] m_awaddr, output logic [7:0] m_awlen, output logic [2:0] m_awsize,
    output logic [1:0] m_awburst, output logic [5:0] m_awid, output logic [3:0] m_awcache,
    output logic [2:0] m_awprot, output logic m_awlock, output logic [3:0] m_awqos,
    output logic m_awvalid, input logic m_awready,
    output logic [127:0] m_wdata, output logic [15:0] m_wstrb, output logic m_wlast,
    output logic m_wvalid, input logic m_wready,
    input logic [1:0] m_bresp, input logic [5:0] m_bid, input logic m_bvalid, output logic m_bready
);
    localparam integer AW = 40+8+3+2+6+4+3+1+4;
    axi_skid #(.W(AW)) ar (.clk, .resetn,
        .in_valid(s_arvalid), .in_ready(s_arready),
        .in_data({s_araddr,s_arlen,s_arsize,s_arburst,s_arid,s_arcache,s_arprot,s_arlock,s_arqos}),
        .out_valid(m_arvalid), .out_ready(m_arready),
        .out_data({m_araddr,m_arlen,m_arsize,m_arburst,m_arid,m_arcache,m_arprot,m_arlock,m_arqos}));
    axi_skid #(.W(AW)) aw (.clk, .resetn,
        .in_valid(s_awvalid), .in_ready(s_awready),
        .in_data({s_awaddr,s_awlen,s_awsize,s_awburst,s_awid,s_awcache,s_awprot,s_awlock,s_awqos}),
        .out_valid(m_awvalid), .out_ready(m_awready),
        .out_data({m_awaddr,m_awlen,m_awsize,m_awburst,m_awid,m_awcache,m_awprot,m_awlock,m_awqos}));
    axi_skid #(.W(128+16+1)) w (.clk, .resetn,
        .in_valid(s_wvalid), .in_ready(s_wready), .in_data({s_wdata,s_wstrb,s_wlast}),
        .out_valid(m_wvalid), .out_ready(m_wready), .out_data({m_wdata,m_wstrb,m_wlast}));
    axi_skid #(.W(128+2+6+1)) r (.clk, .resetn,
        .in_valid(m_rvalid), .in_ready(m_rready), .in_data({m_rdata,m_rresp,m_rid,m_rlast}),
        .out_valid(s_rvalid), .out_ready(s_rready), .out_data({s_rdata,s_rresp,s_rid,s_rlast}));
    axi_skid #(.W(2+6)) b (.clk, .resetn,
        .in_valid(m_bvalid), .in_ready(m_bready), .in_data({m_bresp,m_bid}),
        .out_valid(s_bvalid), .out_ready(s_bready), .out_data({s_bresp,s_bid}));
endmodule
