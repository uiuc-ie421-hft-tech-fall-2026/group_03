`timescale 1ns / 1ps
// Two independent memory ports; the partition controller owns both until drained.
// CHANNEL_*: lane i reads its rows from channel i's slice of the table when they
// all fall in it (see lm_head_dma). CHANNEL_STRIDE=0 reads the contiguous table only.
// INT8_TABLE (BITNET_CHANNEL_IMAGES builds only; 0 = off): address of channel 0's
// int8 head slice (tools/pack_model.py --int8-head). Each lane is then an
// lm_head_two_pass_lane, and the lanes share the best lower bound (global_lb).
module lm_head_parallel_dma #(parameter integer PORTS=2,
    parameter logic [39:0] CHANNEL_TABLE=0, CHANNEL_STRIDE=0, parameter integer CHANNEL_ROWS=0
`ifdef BITNET_CHANNEL_IMAGES
    , parameter logic [39:0] INT8_TABLE=0, parameter integer CAND=64, HB=24, MACW=16
`endif
    ) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_hidden_addr, cmd_logits_addr,
    input logic [31:0] cmd_first_row, cmd_rows,
    input logic cmd_capture,
    input logic ack,
    output logic busy, done,
    output logic [3:0] errors, // descriptor, read, write, engine
    output logic [2:0] engine_errors,
    output logic [31:0] selected_token, completed_rows, cycles, read_beats, write_beats,
    output logic [15:0] selected_logit,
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
    logic [PORTS-1:0] child_cmd_valid,child_cmd_ready,child_done;
    logic [39:0] child_hidden_addr,child_logits_addr[PORTS];
    logic [31:0] child_first_row[PORTS],child_rows[PORTS],child_token[PORTS],child_completed_rows[PORTS],
                 child_read_beats[PORTS],child_write_beats[PORTS];
    logic child_capture;
    logic [3:0] child_errors[PORTS];
    logic [2:0] child_engine_errors[PORTS];
    logic [15:0] child_logit[PORTS];
    lm_head_partition_controller #(.PORTS(PORTS)) controller (
        .clk(clk),
        .resetn(resetn),
        .cmd_valid(cmd_valid),
        .cmd_ready(cmd_ready),
        .cmd_hidden_addr(cmd_hidden_addr),
        .cmd_logits_addr(cmd_logits_addr),
        .cmd_first_row(cmd_first_row),
        .cmd_rows(cmd_rows),
        .cmd_capture(cmd_capture),
        .ack(ack),
        .busy(busy),
        .done(done),
        .errors(errors),
        .engine_errors(engine_errors),
        .selected_token(selected_token),
        .completed_rows(completed_rows),
        .cycles(cycles),
        .read_beats(read_beats),
        .write_beats(write_beats),
        .selected_logit(selected_logit),
        .child_cmd_valid(child_cmd_valid),
        .child_cmd_ready(child_cmd_ready),
        .child_done(child_done),
        .child_hidden_addr(child_hidden_addr),
        .child_logits_addr(child_logits_addr),
        .child_first_row(child_first_row),
        .child_rows(child_rows),
        .child_capture(child_capture),
        .child_errors(child_errors),
        .child_engine_errors(child_engine_errors),
        .child_token(child_token),
        .child_completed_rows(child_completed_rows),
        .child_read_beats(child_read_beats),
        .child_write_beats(child_write_beats),
        .child_logit(child_logit)
    );
`ifdef BITNET_CHANNEL_IMAGES
    // Best lower bound over the lanes in pass 1, three cycles late: masked keys,
    // max of each group of four, max of the groups, each registered (a 16-way
    // compare chain in one cycle missed 245 MHz by 12.8 ns). A late bound is
    // never above the current one, so it only keeps more candidates. A lane only
    // contributes while it runs a two-pass command, and the next command waits
    // for every lane and then loads and converts its hidden vector (thousands of
    // cycles) before its first decision, so no bound reaches another command.
    localparam integer LB_GROUPS=(PORTS+3)/4;
    localparam logic [31:0] LB_NONE=32'h007fffff;
    logic [PORTS-1:0] lb_live;
    logic [31:0] lb_key [PORTS];
    logic [31:0] lb_masked [LB_GROUPS*4];
    logic [31:0] lb_group [LB_GROUPS];
    logic [31:0] global_lb;
    function automatic logic [31:0] lb_max2(input logic [31:0] a, input logic [31:0] b);
        return a>b ? a : b;
    endfunction
    always_ff @(posedge clk) begin
        for (integer i=0;i<LB_GROUPS*4;i++)
            lb_masked[i]<=resetn && i<PORTS && lb_live[i%PORTS] ? lb_key[i%PORTS] : LB_NONE;
        for (integer g=0;g<LB_GROUPS;g++)
            lb_group[g]<=resetn ? lb_max2(lb_max2(lb_masked[4*g],lb_masked[4*g+1]),
                                          lb_max2(lb_masked[4*g+2],lb_masked[4*g+3])) : LB_NONE;
    end
    always_ff @(posedge clk) begin
        logic [31:0] m [LB_GROUPS];
        for (integer g=0;g<LB_GROUPS;g++) m[g]=lb_group[g];
        for (integer w=1;w<LB_GROUPS;w=w*2)
            for (integer g=0;g+w<LB_GROUPS;g=g+2*w) m[g]=lb_max2(m[g],m[g+w]);
        global_lb<=resetn ? m[0] : LB_NONE;
    end
    if (INT8_TABLE!=0) begin : two_pass
        for (genvar i=0;i<PORTS;i++) begin : lane2
            lm_head_two_pass_lane #(.LANE(i),.CHANNEL_TABLE(CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(CHANNEL_ROWS),
                                    .INT8_TABLE(INT8_TABLE),.CAND(CAND),.HB(HB),.MACW(MACW)) dma (
                .clk(clk),
                .resetn(resetn),
                .cmd_valid(child_cmd_valid[i]),
                .cmd_ready(child_cmd_ready[i]),
                .cmd_hidden_addr(child_hidden_addr),
                .cmd_logits_addr(child_logits_addr[i]),
                .cmd_first_row(child_first_row[i]),
                .cmd_rows(child_rows[i]),
                .cmd_capture(child_capture),
                .ack(1'b0),
                .busy(),
                .done(child_done[i]),
                .errors(child_errors[i]),
                .engine_errors(child_engine_errors[i]),
                .selected_token(child_token[i]),
                .completed_rows(child_completed_rows[i]),
                .cycles(),
                .read_beats(child_read_beats[i]),
                .write_beats(child_write_beats[i]),
                .selected_logit(child_logit[i]),
                .global_lb(global_lb),.lb_live(lb_live[i]),.lb_key(lb_key[i]),
                .stat_kept(),.stat_rescored(),.stat_peak(),.stat_overflow(),.stat_invalid(),.stat_two_pass(),
                .m_axi_araddr(m_axi_araddr[i]),
                .m_axi_arlen(m_axi_arlen[i]),
                .m_axi_arsize(m_axi_arsize[i]),
                .m_axi_arburst(m_axi_arburst[i]),
                .m_axi_arid(m_axi_arid[i]),
                .m_axi_arcache(m_axi_arcache[i]),
                .m_axi_arprot(m_axi_arprot[i]),
                .m_axi_arlock(m_axi_arlock[i]),
                .m_axi_arqos(m_axi_arqos[i]),
                .m_axi_arvalid(m_axi_arvalid[i]),
                .m_axi_arready(m_axi_arready[i]),
                .m_axi_rdata(m_axi_rdata[i]),
                .m_axi_rresp(m_axi_rresp[i]),
                .m_axi_rid(m_axi_rid[i]),
                .m_axi_rlast(m_axi_rlast[i]),
                .m_axi_rvalid(m_axi_rvalid[i]),
                .m_axi_rready(m_axi_rready[i]),
                .m_axi_awaddr(m_axi_awaddr[i]),
                .m_axi_awlen(m_axi_awlen[i]),
                .m_axi_awsize(m_axi_awsize[i]),
                .m_axi_awburst(m_axi_awburst[i]),
                .m_axi_awid(m_axi_awid[i]),
                .m_axi_awcache(m_axi_awcache[i]),
                .m_axi_awprot(m_axi_awprot[i]),
                .m_axi_awlock(m_axi_awlock[i]),
                .m_axi_awqos(m_axi_awqos[i]),
                .m_axi_awvalid(m_axi_awvalid[i]),
                .m_axi_awready(m_axi_awready[i]),
                .m_axi_wdata(m_axi_wdata[i]),
                .m_axi_wstrb(m_axi_wstrb[i]),
                .m_axi_wlast(m_axi_wlast[i]),
                .m_axi_wvalid(m_axi_wvalid[i]),
                .m_axi_wready(m_axi_wready[i]),
                .m_axi_bresp(m_axi_bresp[i]),
                .m_axi_bid(m_axi_bid[i]),
                .m_axi_bvalid(m_axi_bvalid[i]),
                .m_axi_bready(m_axi_bready[i])
            );
        end
    end else begin : bf16
        for (genvar i=0;i<PORTS;i++) begin : lane
            lm_head_dma #(.LANE(i),.CHANNEL_TABLE(CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(CHANNEL_ROWS)) dma (
                .clk(clk),
                .resetn(resetn),
                .cmd_valid(child_cmd_valid[i]),
                .cmd_ready(child_cmd_ready[i]),
                .cmd_hidden_addr(child_hidden_addr),
                .cmd_logits_addr(child_logits_addr[i]),
                .cmd_first_row(child_first_row[i]),
                .cmd_rows(child_rows[i]),
                .cmd_capture(child_capture),
                .ack(1'b0),
                .busy(),
                .done(child_done[i]),
                .errors(child_errors[i]),
                .engine_errors(child_engine_errors[i]),
                .selected_token(child_token[i]),
                .completed_rows(child_completed_rows[i]),
                .cycles(),
                .read_beats(child_read_beats[i]),
                .write_beats(child_write_beats[i]),
                .selected_logit(child_logit[i]),
                .m_axi_araddr(m_axi_araddr[i]),
                .m_axi_arlen(m_axi_arlen[i]),
                .m_axi_arsize(m_axi_arsize[i]),
                .m_axi_arburst(m_axi_arburst[i]),
                .m_axi_arid(m_axi_arid[i]),
                .m_axi_arcache(m_axi_arcache[i]),
                .m_axi_arprot(m_axi_arprot[i]),
                .m_axi_arlock(m_axi_arlock[i]),
                .m_axi_arqos(m_axi_arqos[i]),
                .m_axi_arvalid(m_axi_arvalid[i]),
                .m_axi_arready(m_axi_arready[i]),
                .m_axi_rdata(m_axi_rdata[i]),
                .m_axi_rresp(m_axi_rresp[i]),
                .m_axi_rid(m_axi_rid[i]),
                .m_axi_rlast(m_axi_rlast[i]),
                .m_axi_rvalid(m_axi_rvalid[i]),
                .m_axi_rready(m_axi_rready[i]),
                .m_axi_awaddr(m_axi_awaddr[i]),
                .m_axi_awlen(m_axi_awlen[i]),
                .m_axi_awsize(m_axi_awsize[i]),
                .m_axi_awburst(m_axi_awburst[i]),
                .m_axi_awid(m_axi_awid[i]),
                .m_axi_awcache(m_axi_awcache[i]),
                .m_axi_awprot(m_axi_awprot[i]),
                .m_axi_awlock(m_axi_awlock[i]),
                .m_axi_awqos(m_axi_awqos[i]),
                .m_axi_awvalid(m_axi_awvalid[i]),
                .m_axi_awready(m_axi_awready[i]),
                .m_axi_wdata(m_axi_wdata[i]),
                .m_axi_wstrb(m_axi_wstrb[i]),
                .m_axi_wlast(m_axi_wlast[i]),
                .m_axi_wvalid(m_axi_wvalid[i]),
                .m_axi_wready(m_axi_wready[i]),
                .m_axi_bresp(m_axi_bresp[i]),
                .m_axi_bid(m_axi_bid[i]),
                .m_axi_bvalid(m_axi_bvalid[i]),
                .m_axi_bready(m_axi_bready[i])
            );
        end
    end
`else
    for (genvar i=0;i<PORTS;i++) begin : lane
        lm_head_dma #(.LANE(i),.CHANNEL_TABLE(CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(CHANNEL_ROWS)) dma (
            .clk(clk),
            .resetn(resetn),
            .cmd_valid(child_cmd_valid[i]),
            .cmd_ready(child_cmd_ready[i]),
            .cmd_hidden_addr(child_hidden_addr),
            .cmd_logits_addr(child_logits_addr[i]),
            .cmd_first_row(child_first_row[i]),
            .cmd_rows(child_rows[i]),
            .cmd_capture(child_capture),
            .ack(1'b0),
            .busy(),
            .done(child_done[i]),
            .errors(child_errors[i]),
            .engine_errors(child_engine_errors[i]),
            .selected_token(child_token[i]),
            .completed_rows(child_completed_rows[i]),
            .cycles(),
            .read_beats(child_read_beats[i]),
            .write_beats(child_write_beats[i]),
            .selected_logit(child_logit[i]),
            .m_axi_araddr(m_axi_araddr[i]),
            .m_axi_arlen(m_axi_arlen[i]),
            .m_axi_arsize(m_axi_arsize[i]),
            .m_axi_arburst(m_axi_arburst[i]),
            .m_axi_arid(m_axi_arid[i]),
            .m_axi_arcache(m_axi_arcache[i]),
            .m_axi_arprot(m_axi_arprot[i]),
            .m_axi_arlock(m_axi_arlock[i]),
            .m_axi_arqos(m_axi_arqos[i]),
            .m_axi_arvalid(m_axi_arvalid[i]),
            .m_axi_arready(m_axi_arready[i]),
            .m_axi_rdata(m_axi_rdata[i]),
            .m_axi_rresp(m_axi_rresp[i]),
            .m_axi_rid(m_axi_rid[i]),
            .m_axi_rlast(m_axi_rlast[i]),
            .m_axi_rvalid(m_axi_rvalid[i]),
            .m_axi_rready(m_axi_rready[i]),
            .m_axi_awaddr(m_axi_awaddr[i]),
            .m_axi_awlen(m_axi_awlen[i]),
            .m_axi_awsize(m_axi_awsize[i]),
            .m_axi_awburst(m_axi_awburst[i]),
            .m_axi_awid(m_axi_awid[i]),
            .m_axi_awcache(m_axi_awcache[i]),
            .m_axi_awprot(m_axi_awprot[i]),
            .m_axi_awlock(m_axi_awlock[i]),
            .m_axi_awqos(m_axi_awqos[i]),
            .m_axi_awvalid(m_axi_awvalid[i]),
            .m_axi_awready(m_axi_awready[i]),
            .m_axi_wdata(m_axi_wdata[i]),
            .m_axi_wstrb(m_axi_wstrb[i]),
            .m_axi_wlast(m_axi_wlast[i]),
            .m_axi_wvalid(m_axi_wvalid[i]),
            .m_axi_wready(m_axi_wready[i]),
            .m_axi_bresp(m_axi_bresp[i]),
            .m_axi_bid(m_axi_bid[i]),
            .m_axi_bvalid(m_axi_bvalid[i]),
            .m_axi_bready(m_axi_bready[i])
        );
    end
`endif
endmodule
