`timescale 1ns / 1ps
// Own every selected memory port until all row partitions have drained.
// WEIGHT_PREFETCH: per-lane weight prefetch FIFO depth in beats (0 = off); see matvec_dma.
module matvec_parallel_dma #(parameter integer RADIX3=1, PORTS=2, SHARED_QUANT=0, parameter string MUL_STYLE="dsp",
    parameter logic [39:0] CHANNEL_BASE=0, CHANNEL_STRIDE=0, parameter integer WEIGHT_PREFETCH=0) (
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
    logic [PORTS-1:0] child_cmd_valid,child_cmd_ready,child_done;
    logic [8:0] child_errors[PORTS];
    logic [31:0] child_read_beats[PORTS],child_write_beats[PORTS],child_read_wait[PORTS],child_compute_stalls[PORTS];
    logic [39:0] child_activation_addr,child_weight_addr[PORTS],child_result_addr[PORTS],child_scale_addr;
    logic [15:0] child_cols,child_rows[PORTS],child_weight_scale;
    logic child_int16,child_bf16_output,child_bf16_input,child_scale_from_ddr;
    logic signed [8:0] child_shift;
    logic [39:0] lane_axi_araddr[PORTS];
    logic [7:0] lane_axi_arlen[PORTS];
    logic [2:0] lane_axi_arsize[PORTS];
    logic [1:0] lane_axi_arburst[PORTS];
    logic [5:0] lane_axi_arid[PORTS];
    logic [3:0] lane_axi_arcache[PORTS];
    logic [2:0] lane_axi_arprot[PORTS];
    logic lane_axi_arlock[PORTS];
    logic [3:0] lane_axi_arqos[PORTS];
    logic lane_axi_arvalid[PORTS];
    logic lane_axi_rready[PORTS];
    logic [39:0] lane_axi_awaddr[PORTS];
    logic [7:0] lane_axi_awlen[PORTS];
    logic [2:0] lane_axi_awsize[PORTS];
    logic [1:0] lane_axi_awburst[PORTS];
    logic [5:0] lane_axi_awid[PORTS];
    logic [3:0] lane_axi_awcache[PORTS];
    logic [2:0] lane_axi_awprot[PORTS];
    logic lane_axi_awlock[PORTS];
    logic [3:0] lane_axi_awqos[PORTS];
    logic lane_axi_awvalid[PORTS];
    logic [127:0] lane_axi_wdata[PORTS];
    logic [15:0] lane_axi_wstrb[PORTS];
    logic lane_axi_wlast[PORTS];
    logic lane_axi_wvalid[PORTS];
    logic lane_axi_bready[PORTS];
    logic lane_axi_arready[PORTS];
    logic [127:0] lane_axi_rdata[PORTS];
    logic [1:0] lane_axi_rresp[PORTS];
    logic [5:0] lane_axi_rid[PORTS];
    logic lane_axi_rlast[PORTS];
    logic lane_axi_rvalid[PORTS];
    logic lane_axi_awready[PORTS];
    logic lane_axi_wready[PORTS];
    logic [1:0] lane_axi_bresp[PORTS];
    logic [5:0] lane_axi_bid[PORTS];
    logic lane_axi_bvalid[PORTS];
    logic [39:0] prep_axi_araddr;
    logic [7:0] prep_axi_arlen;
    logic [2:0] prep_axi_arsize;
    logic [1:0] prep_axi_arburst;
    logic [5:0] prep_axi_arid;
    logic [3:0] prep_axi_arcache;
    logic [2:0] prep_axi_arprot;
    logic prep_axi_arlock;
    logic [3:0] prep_axi_arqos;
    logic prep_axi_arvalid;
    logic prep_axi_rready;
    logic prep_axi_arready;
    logic [127:0] prep_axi_rdata;
    logic [1:0] prep_axi_rresp;
    logic [5:0] prep_axi_rid;
    logic prep_axi_rlast;
    logic prep_axi_rvalid;
    logic ctrl_ready,ctrl_busy,ctrl_done;
    logic [8:0] ctrl_errors;
    logic [31:0] ctrl_cycles,ctrl_reads,ctrl_wait;
    logic [PORTS-1:0] pending_cmd,admit_ready,started,enabled,external_ready,external_valid;
    logic [127:0] external_data,prep_data;
    logic external_last,prep_valid,prep_last,prep_take;
    logic signed [8:0] external_shift;
    logic [2:0] quant_errors;
    logic quant_ready,quant_done,reader_ready,reader_done,reader_error;
    logic [31:0] reader_beats,reader_wait,prep_reads,prep_wait;
    logic [8:0] shared_errors;
    logic command_shared,shared_live;
    typedef enum logic [1:0] {PREP_IDLE,PREP_START,PREP_READ,PREP_FEED} prep_state_t;
    prep_state_t prep_state;
    wire prep_owner=prep_state==PREP_START || prep_state==PREP_READ;
    wire prep_start=prep_state==PREP_START && reader_ready && quant_ready;
    wire launch_allowed=!command_shared || prep_state==PREP_FEED;
    assign cmd_ready=ctrl_ready && !shared_live;
    assign busy=ctrl_busy || shared_live;
    assign done=ctrl_done && !shared_live;
    assign errors=ctrl_errors | shared_errors;
    assign read_beats=ctrl_reads+prep_reads;
    assign read_wait=ctrl_wait+prep_wait;
    for(genvar p=0;p<PORTS;p++) begin : shared_connections
        assign child_cmd_valid[p]=pending_cmd[p] && launch_allowed;
        assign admit_ready[p]=child_cmd_ready[p] && launch_allowed;
        assign enabled[p]=child_rows[p]!=0;
        assign m_axi_araddr[p]=prep_owner && p==0 ? prep_axi_araddr : lane_axi_araddr[p];
        assign m_axi_arlen[p]=prep_owner && p==0 ? prep_axi_arlen : lane_axi_arlen[p];
        assign m_axi_arsize[p]=prep_owner && p==0 ? prep_axi_arsize : lane_axi_arsize[p];
        assign m_axi_arburst[p]=prep_owner && p==0 ? prep_axi_arburst : lane_axi_arburst[p];
        assign m_axi_arid[p]=prep_owner && p==0 ? prep_axi_arid : lane_axi_arid[p];
        assign m_axi_arcache[p]=prep_owner && p==0 ? prep_axi_arcache : lane_axi_arcache[p];
        assign m_axi_arprot[p]=prep_owner && p==0 ? prep_axi_arprot : lane_axi_arprot[p];
        assign m_axi_arlock[p]=prep_owner && p==0 ? prep_axi_arlock : lane_axi_arlock[p];
        assign m_axi_arqos[p]=prep_owner && p==0 ? prep_axi_arqos : lane_axi_arqos[p];
        assign m_axi_arvalid[p]=prep_owner && p==0 ? prep_axi_arvalid : lane_axi_arvalid[p];
        assign m_axi_rready[p]=prep_owner && p==0 ? prep_axi_rready : lane_axi_rready[p];
        assign m_axi_awaddr[p]=lane_axi_awaddr[p];
        assign m_axi_awlen[p]=lane_axi_awlen[p];
        assign m_axi_awsize[p]=lane_axi_awsize[p];
        assign m_axi_awburst[p]=lane_axi_awburst[p];
        assign m_axi_awid[p]=lane_axi_awid[p];
        assign m_axi_awcache[p]=lane_axi_awcache[p];
        assign m_axi_awprot[p]=lane_axi_awprot[p];
        assign m_axi_awlock[p]=lane_axi_awlock[p];
        assign m_axi_awqos[p]=lane_axi_awqos[p];
        assign m_axi_awvalid[p]=lane_axi_awvalid[p];
        assign m_axi_wdata[p]=lane_axi_wdata[p];
        assign m_axi_wstrb[p]=lane_axi_wstrb[p];
        assign m_axi_wlast[p]=lane_axi_wlast[p];
        assign m_axi_wvalid[p]=lane_axi_wvalid[p];
        assign m_axi_bready[p]=lane_axi_bready[p];
        assign lane_axi_arready[p]=m_axi_arready[p] && !(prep_owner && p==0);
        assign lane_axi_rdata[p]=m_axi_rdata[p];
        assign lane_axi_rresp[p]=m_axi_rresp[p];
        assign lane_axi_rid[p]=m_axi_rid[p];
        assign lane_axi_rlast[p]=m_axi_rlast[p];
        assign lane_axi_rvalid[p]=m_axi_rvalid[p] && !(prep_owner && p==0);
        assign lane_axi_awready[p]=m_axi_awready[p];
        assign lane_axi_wready[p]=m_axi_wready[p];
        assign lane_axi_bresp[p]=m_axi_bresp[p];
        assign lane_axi_bid[p]=m_axi_bid[p];
        assign lane_axi_bvalid[p]=m_axi_bvalid[p];
    end
    assign prep_axi_arready=m_axi_arready[0] && prep_owner;
    assign prep_axi_rdata=m_axi_rdata[0];
    assign prep_axi_rresp=m_axi_rresp[0];
    assign prep_axi_rid=m_axi_rid[0];
    assign prep_axi_rlast=m_axi_rlast[0];
    assign prep_axi_rvalid=m_axi_rvalid[0] && prep_owner;
    always_ff @(posedge clk) begin
        if(!resetn) begin
            prep_state<=PREP_IDLE;command_shared<=0;shared_live<=0;started<=0;
            prep_reads<=0;prep_wait<=0;shared_errors<=0;cycles<=0;
        end else if(cmd_valid && cmd_ready) begin
            prep_state<=PREP_IDLE;command_shared<=SHARED_QUANT && cmd_bf16_input;
            shared_live<=0;started<=0;prep_reads<=0;prep_wait<=0;shared_errors<=0;cycles<=0;
        end else begin
            if(busy) cycles<=cycles+1;
            for(integer p=0;p<PORTS;p++)
                if(child_cmd_valid[p] && child_cmd_ready[p]) started[p]<=1;
            case(prep_state)
                PREP_IDLE: if(command_shared && (|pending_cmd)) begin
                    prep_state<=PREP_START;shared_live<=1;
                end
                PREP_START: if(prep_start) prep_state<=PREP_READ;
                PREP_READ: if(reader_done) begin
                    prep_reads<=reader_beats;prep_wait<=reader_wait;
                    if(reader_error) shared_errors[1]<=1;
                    prep_state<=PREP_FEED;
                end
                PREP_FEED: begin
                    if(quant_done && (|quant_errors)) shared_errors[8]<=1;
                    if(quant_done && ctrl_done) begin shared_live<=0;prep_state<=PREP_IDLE;end
                end
            endcase
        end
    end
    if(SHARED_QUANT) begin : shared_preparation
        bf16_shared_quantizer #(.PORTS(PORTS)) quantizer (
            .clk(clk),.resetn(resetn),.cmd_valid(prep_start),.cmd_ready(quant_ready),
            .cmd_cols(child_cols),.cmd_enable(enabled),.cancel_mask(started & child_done),
            .busy(),.done(quant_done),.errors(quant_errors),
            .in_data(prep_data),.in_valid(prep_valid),.in_last(prep_last),.in_ready(prep_take),
            .out_data(external_data),.out_valid(external_valid),.out_last(external_last),
            .out_ready(external_ready),.out_shift(external_shift)
        );
        axi_read_stream reader (
            .clk(clk),.resetn(resetn),.cmd_valid(prep_start),.cmd_ready(reader_ready),
            .cmd_addr(child_activation_addr),.cmd_bytes({16'd0,child_cols}<<1),
            .busy(),.done(reader_done),.error(reader_error),
            .data(prep_data),.data_valid(prep_valid),.data_last(prep_last),.data_ready(prep_take),
            .cycles(),.beats(reader_beats),.address_stalls(),.data_stalls(),.memory_wait(reader_wait),
            .m_axi_araddr(prep_axi_araddr),
            .m_axi_arlen(prep_axi_arlen),
            .m_axi_arsize(prep_axi_arsize),
            .m_axi_arburst(prep_axi_arburst),
            .m_axi_arid(prep_axi_arid),
            .m_axi_arcache(prep_axi_arcache),
            .m_axi_arprot(prep_axi_arprot),
            .m_axi_arlock(prep_axi_arlock),
            .m_axi_arqos(prep_axi_arqos),
            .m_axi_arvalid(prep_axi_arvalid),
            .m_axi_rready(prep_axi_rready),
            .m_axi_arready(prep_axi_arready),
            .m_axi_rdata(prep_axi_rdata),
            .m_axi_rresp(prep_axi_rresp),
            .m_axi_rid(prep_axi_rid),
            .m_axi_rlast(prep_axi_rlast),
            .m_axi_rvalid(prep_axi_rvalid)
        );
    end else begin : no_shared_preparation
        assign prep_axi_araddr='0;
        assign prep_axi_arlen='0;
        assign prep_axi_arsize='0;
        assign prep_axi_arburst='0;
        assign prep_axi_arid='0;
        assign prep_axi_arcache='0;
        assign prep_axi_arprot='0;
        assign prep_axi_arlock='0;
        assign prep_axi_arqos='0;
        assign prep_axi_arvalid='0;
        assign prep_axi_rready='0;
        assign reader_ready=0;assign reader_done=0;assign reader_error=0;
        assign reader_beats=0;assign reader_wait=0;assign quant_ready=0;assign quant_done=0;
        assign quant_errors=0;assign external_data=0;assign external_valid=0;
        assign external_last=0;assign external_shift=0;
    end
    matvec_partition_controller #(.RADIX3(RADIX3),.PORTS(PORTS),.CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE)) controller (
        .clk(clk),
        .resetn(resetn),
        .cmd_valid(cmd_valid && !shared_live),
        .cmd_ready(ctrl_ready),
        .cmd_activation_addr(cmd_activation_addr),
        .cmd_weight_addr(cmd_weight_addr),
        .cmd_result_addr(cmd_result_addr),
        .cmd_cols(cmd_cols),
        .cmd_rows(cmd_rows),
        .cmd_int16(cmd_int16),
        .cmd_bf16_output(cmd_bf16_output),
        .cmd_bf16_input(cmd_bf16_input),
        .cmd_shift(cmd_shift),
        .cmd_weight_scale(cmd_weight_scale),
        .cmd_scale_from_ddr(cmd_scale_from_ddr),
        .cmd_scale_addr(cmd_scale_addr),
        .ack(ack && !shared_live),
        .busy(ctrl_busy),
        .done(ctrl_done),
        .errors(ctrl_errors),
        .cycles(ctrl_cycles),
        .read_beats(ctrl_reads),
        .write_beats(write_beats),
        .read_wait(ctrl_wait),
        .compute_stalls(compute_stalls),
        .child_cmd_valid(pending_cmd),
        .child_cmd_ready(admit_ready),
        .child_done(child_done),
        .child_errors(child_errors),
        .child_read_beats(child_read_beats),
        .child_write_beats(child_write_beats),
        .child_read_wait(child_read_wait),
        .child_compute_stalls(child_compute_stalls),
        .child_activation_addr(child_activation_addr),
        .child_weight_addr(child_weight_addr),
        .child_result_addr(child_result_addr),
        .child_scale_addr(child_scale_addr),
        .child_cols(child_cols),
        .child_rows(child_rows),
        .child_weight_scale(child_weight_scale),
        .child_int16(child_int16),
        .child_bf16_output(child_bf16_output),
        .child_bf16_input(child_bf16_input),
        .child_scale_from_ddr(child_scale_from_ddr),
        .child_shift(child_shift)
    );
    for (genvar i=0;i<PORTS;i++) begin : lane
        matvec_dma #(.RADIX3(RADIX3),.EXTERNAL_QUANT(SHARED_QUANT),.MUL_STYLE(MUL_STYLE),.PREFETCH(WEIGHT_PREFETCH)) dma (
            .external_data(external_data),.external_valid(external_valid[i]),.external_last(external_last),.external_shift(external_shift),.external_errors(quant_errors),.external_ready(external_ready[i]),
            .clk(clk),
            .resetn(resetn),
            .cmd_valid(child_cmd_valid[i]),
            .cmd_ready(child_cmd_ready[i]),
            .cmd_activation_addr(child_activation_addr),
            .cmd_weight_addr(child_weight_addr[i]),
            .cmd_result_addr(child_result_addr[i]),
            .cmd_cols(child_cols),
            .cmd_rows(child_rows[i]),
            .cmd_int16(child_int16),
            .cmd_bf16_output(child_bf16_output),
            .cmd_bf16_input(child_bf16_input),
            .cmd_shift(child_shift),
            .cmd_weight_scale(child_weight_scale),
            .cmd_scale_from_ddr(child_scale_from_ddr),
            .cmd_scale_addr(child_scale_addr),
            .ack(1'b0),
            .busy(),
            .done(child_done[i]),
            .errors(child_errors[i]),
            .cycles(),
            .read_beats(child_read_beats[i]),
            .write_beats(child_write_beats[i]),
            .read_wait(child_read_wait[i]),
            .compute_stalls(child_compute_stalls[i]),
            .m_axi_araddr(lane_axi_araddr[i]),
            .m_axi_arlen(lane_axi_arlen[i]),
            .m_axi_arsize(lane_axi_arsize[i]),
            .m_axi_arburst(lane_axi_arburst[i]),
            .m_axi_arid(lane_axi_arid[i]),
            .m_axi_arcache(lane_axi_arcache[i]),
            .m_axi_arprot(lane_axi_arprot[i]),
            .m_axi_arlock(lane_axi_arlock[i]),
            .m_axi_arqos(lane_axi_arqos[i]),
            .m_axi_arvalid(lane_axi_arvalid[i]),
            .m_axi_arready(lane_axi_arready[i]),
            .m_axi_rdata(lane_axi_rdata[i]),
            .m_axi_rresp(lane_axi_rresp[i]),
            .m_axi_rid(lane_axi_rid[i]),
            .m_axi_rlast(lane_axi_rlast[i]),
            .m_axi_rvalid(lane_axi_rvalid[i]),
            .m_axi_rready(lane_axi_rready[i]),
            .m_axi_awaddr(lane_axi_awaddr[i]),
            .m_axi_awlen(lane_axi_awlen[i]),
            .m_axi_awsize(lane_axi_awsize[i]),
            .m_axi_awburst(lane_axi_awburst[i]),
            .m_axi_awid(lane_axi_awid[i]),
            .m_axi_awcache(lane_axi_awcache[i]),
            .m_axi_awprot(lane_axi_awprot[i]),
            .m_axi_awlock(lane_axi_awlock[i]),
            .m_axi_awqos(lane_axi_awqos[i]),
            .m_axi_awvalid(lane_axi_awvalid[i]),
            .m_axi_awready(lane_axi_awready[i]),
            .m_axi_wdata(lane_axi_wdata[i]),
            .m_axi_wstrb(lane_axi_wstrb[i]),
            .m_axi_wlast(lane_axi_wlast[i]),
            .m_axi_wvalid(lane_axi_wvalid[i]),
            .m_axi_wready(lane_axi_wready[i]),
            .m_axi_bresp(lane_axi_bresp[i]),
            .m_axi_bid(lane_axi_bid[i]),
            .m_axi_bvalid(lane_axi_bvalid[i]),
            .m_axi_bready(lane_axi_bready[i])
        );
    end
endmodule
