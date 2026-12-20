`timescale 1ns / 1ps
// Stream two BF16 operand vectors out of reserved DDR through the vector core
// and write the BF16 result back. The first vector is fetched and cached, then
// the second is fetched while results drain, so one AXI read port serves both
// passes. A result may overlap the first operand, which makes residual and
// normalization updates in place legal; overlapping the second operand is not.
// Operation 5 instead streams 128-element heads through position-generated
// RoPE. It permits exact in-place output, but rejects partial input overlap.
module vector_dma #(
    parameter integer MAX_LEN=6912,
    // Elements per cycle in the vector core (U55C, BITNET_CHANNEL_PORTS only):
    // 2..8 select bf16_vector_core_wide. 1 is the KV260 core.
    parameter integer LANES=1
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [2:0] cmd_op,
    input logic [15:0] cmd_length,
    input logic [15:0] cmd_position,
    input logic [31:0] cmd_epsilon,
    input logic [39:0] cmd_a_addr, cmd_b_addr, cmd_y_addr,
    input logic ack,
    output logic busy, done,
    output logic [6:0] errors, // command, core[3:0], AXI read, AXI write
    output logic [31:0] cycles, read_beats, write_beats, read_wait,
    output logic [31:0] inverse,
    output logic [39:0] m_axi_araddr,
    output logic [7:0] m_axi_arlen,
    output logic [2:0] m_axi_arsize,
    output logic [1:0] m_axi_arburst,
    output logic [5:0] m_axi_arid,
    output logic [3:0] m_axi_arcache,
    output logic [2:0] m_axi_arprot,
    output logic m_axi_arlock,
    output logic [3:0] m_axi_arqos,
    output logic m_axi_arvalid,
    input logic m_axi_arready,
    input logic [127:0] m_axi_rdata,
    input logic [1:0] m_axi_rresp,
    input logic [5:0] m_axi_rid,
    input logic m_axi_rlast, m_axi_rvalid,
    output logic m_axi_rready,
    output logic [39:0] m_axi_awaddr,
    output logic [7:0] m_axi_awlen,
    output logic [2:0] m_axi_awsize,
    output logic [1:0] m_axi_awburst,
    output logic [5:0] m_axi_awid,
    output logic [3:0] m_axi_awcache,
    output logic [2:0] m_axi_awprot,
    output logic m_axi_awlock,
    output logic [3:0] m_axi_awqos,
    output logic m_axi_awvalid,
    input logic m_axi_awready,
    output logic [127:0] m_axi_wdata,
    output logic [15:0] m_axi_wstrb,
    output logic m_axi_wlast, m_axi_wvalid,
    input logic m_axi_wready,
    input logic [1:0] m_axi_bresp,
    input logic [5:0] m_axi_bid,
    input logic m_axi_bvalid,
    output logic m_axi_bready
);
    import bitnet_board_pkg::*;
    typedef enum logic [2:0] {IDLE,CALCULATE_ENDS,VALIDATE,START,FIRST,SECOND_START,SECOND,DRAIN} state_t;
    state_t state;
    logic [39:0] a_addr, b_addr, y_addr;
    logic [31:0] vector_bytes, epsilon;
    logic [15:0] length, position;
    logic [2:0] operation;
    logic binary;
    logic rd_ready, rd_done, rd_error, wr_ready, wr_done, wr_error;
    logic [127:0] rd_data;
    logic rd_valid, rd_take, rd_last;
    logic [31:0] rd_beats, rd_wait, wr_beats;
    logic core_ready, core_done, core_a_ready, core_b_ready;
    logic [3:0] core_errors;
    logic [127:0] core_data;
    logic core_valid, core_last;
    logic wr_take;
    logic core_finished, write_finished;

    wire [31:0] new_bytes={15'd0,cmd_length,1'b0};
    wire new_binary=cmd_op==3'd1 || cmd_op==3'd2 || cmd_op==3'd4;
    wire rope=operation==3'd5;
    logic [40:0] a_end,b_end,y_end;
    logic descriptor_valid;
    wire valid_command=descriptor_valid && a_end<=DDR_LIMIT && y_end<=DDR_LIMIT &&
                       (!binary || b_end<=DDR_LIMIT) &&
                       (!binary || y_end<={1'b0,b_addr} || {1'b0,y_addr}>=b_end) &&
                       // RoPE permits exact in-place or disjoint output only.
                       (!rope || y_addr==a_addr || y_end<={1'b0,a_addr} ||
                        {1'b0,y_addr}>=a_end);
    wire start_fire=state==START && rd_ready && wr_ready && core_ready;
    wire second_start=state==SECOND_START && rd_ready;

    assign cmd_ready=resetn && !busy;
    assign rd_take=state==FIRST ? core_a_ready : state==SECOND && core_b_ready;

    logic vec_ready,vec_done,vec_a_ready,vec_valid,vec_last;
    logic [3:0] vec_errors;
    logic [127:0] vec_data,rope_data;
    logic [31:0] vec_inverse;
    logic rope_ready,rope_done,rope_a_ready,rope_valid,rope_last;
    logic [2:0] rope_errors;
    assign core_ready=rope ? rope_ready : vec_ready;
    assign core_done=rope ? rope_done : vec_done;
    assign core_a_ready=rope ? rope_a_ready : vec_a_ready;
    assign core_errors=rope ? {rope_errors[2],1'b0,rope_errors[1:0]} : vec_errors;
    assign core_data=rope ? rope_data : vec_data;
    assign core_valid=rope ? rope_valid : vec_valid;
    assign core_last=rope ? rope_last : vec_last;
    assign inverse=rope ? 32'd0 : vec_inverse;
`ifdef BITNET_CHANNEL_PORTS
    if (LANES>1) begin : wide
        bf16_vector_core_wide #(.MAX_LEN(MAX_LEN),.LANES(LANES)) core (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire && !rope),.cmd_ready(vec_ready),
        .cmd_op(operation),.cmd_length(length),.cmd_epsilon(epsilon),.ack(ack),
        .busy(),.done(vec_done),.errors(vec_errors),.out_inverse(vec_inverse),
        .a_data(rd_data),.a_valid(rd_valid && state==FIRST && !rope),.a_last(rd_last),.a_ready(vec_a_ready),
        .b_data(rd_data),.b_valid(rd_valid && state==SECOND),.b_last(rd_last),.b_ready(core_b_ready),
        .out_data(vec_data),.out_valid(vec_valid),.out_last(vec_last),.out_ready(wr_take && !rope)
    );
    end else begin : narrow
`endif
    bf16_vector_core #(.MAX_LEN(MAX_LEN)) core (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire && !rope),.cmd_ready(vec_ready),
        .cmd_op(operation),.cmd_length(length),.cmd_epsilon(epsilon),.ack(ack),
        .busy(),.done(vec_done),.errors(vec_errors),.out_inverse(vec_inverse),
        .a_data(rd_data),.a_valid(rd_valid && state==FIRST && !rope),.a_last(rd_last),.a_ready(vec_a_ready),
        .b_data(rd_data),.b_valid(rd_valid && state==SECOND),.b_last(rd_last),.b_ready(core_b_ready),
        .out_data(vec_data),.out_valid(vec_valid),.out_last(vec_last),.out_ready(wr_take && !rope)
    );
`ifdef BITNET_CHANNEL_PORTS
    end
`endif
    rope_head_engine rotation (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire && rope),.cmd_ready(rope_ready),
        .cmd_position(position),.cmd_heads(length[12:7]),.ack(ack),
        .busy(),.done(rope_done),.errors(rope_errors),
        .in_data(rd_data),.in_valid(rd_valid && state==FIRST && rope),.in_last(rd_last),.in_ready(rope_a_ready),
        .out_data(rope_data),.out_valid(rope_valid),.out_last(rope_last),.out_ready(wr_take && rope)
    );
    axi_read_stream reader (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire || second_start),.cmd_ready(rd_ready),
        .cmd_addr(state==START ? a_addr : b_addr),.cmd_bytes(vector_bytes),
        .busy(),.done(rd_done),.error(rd_error),
        .data(rd_data),.data_valid(rd_valid),.data_ready(rd_take),.data_last(rd_last),
        .cycles(),.beats(rd_beats),.address_stalls(),.data_stalls(),.memory_wait(rd_wait),
        .m_axi_araddr(m_axi_araddr),
        .m_axi_arlen(m_axi_arlen),
        .m_axi_arsize(m_axi_arsize),
        .m_axi_arburst(m_axi_arburst),
        .m_axi_arid(m_axi_arid),
        .m_axi_arcache(m_axi_arcache),
        .m_axi_arprot(m_axi_arprot),
        .m_axi_arlock(m_axi_arlock),
        .m_axi_arqos(m_axi_arqos),
        .m_axi_arvalid(m_axi_arvalid),
        .m_axi_arready(m_axi_arready),
        .m_axi_rdata(m_axi_rdata),
        .m_axi_rresp(m_axi_rresp),
        .m_axi_rid(m_axi_rid),
        .m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid(m_axi_rvalid),
        .m_axi_rready(m_axi_rready)
    );
    axi_write_stream writer (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire),.cmd_ready(wr_ready),
        .cmd_addr(y_addr),.cmd_bytes(vector_bytes),.busy(),.done(wr_done),.error(wr_error),
        .data(core_data),.data_valid(core_valid),.data_ready(wr_take),.data_last(core_last),
        .cycles(),.beats(wr_beats),.address_stalls(),.data_stalls(),.response_wait(),
        .m_axi_awaddr(m_axi_awaddr),
        .m_axi_awlen(m_axi_awlen),
        .m_axi_awsize(m_axi_awsize),
        .m_axi_awburst(m_axi_awburst),
        .m_axi_awid(m_axi_awid),
        .m_axi_awcache(m_axi_awcache),
        .m_axi_awprot(m_axi_awprot),
        .m_axi_awlock(m_axi_awlock),
        .m_axi_awqos(m_axi_awqos),
        .m_axi_awvalid(m_axi_awvalid),
        .m_axi_awready(m_axi_awready),
        .m_axi_wdata(m_axi_wdata),
        .m_axi_wstrb(m_axi_wstrb),
        .m_axi_wlast(m_axi_wlast),
        .m_axi_wvalid(m_axi_wvalid),
        .m_axi_wready(m_axi_wready),
        .m_axi_bresp(m_axi_bresp),
        .m_axi_bid(m_axi_bid),
        .m_axi_bvalid(m_axi_bvalid),
        .m_axi_bready(m_axi_bready)
    );

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0;
            a_addr<=0; b_addr<=0; y_addr<=0; vector_bytes<=0; binary<=0;
            operation<=0; length<=0; epsilon<=0; position<=0;
            cycles<=0; read_beats<=0; write_beats<=0; read_wait<=0;
            core_finished<=0; write_finished<=0;
            a_end<=0; b_end<=0; y_end<=0; descriptor_valid<=0;
        end else begin
            if (ack) done<=0;
            if (cmd_valid && cmd_ready) begin
                a_addr<=cmd_a_addr; b_addr<=cmd_b_addr; y_addr<=cmd_y_addr;
                vector_bytes<=new_bytes; binary<=new_binary;
                operation<=cmd_op; length<=cmd_length; epsilon<=cmd_epsilon; position<=cmd_position;
                done<=0; errors<=0; core_finished<=0; write_finished<=0;
                cycles<=0; read_beats<=0; write_beats<=0; read_wait<=0;
                state<=CALCULATE_ENDS; busy<=1;
            end
            if (state==CALCULATE_ENDS) begin
                a_end<={1'b0,a_addr}+{9'd0,vector_bytes};
                b_end<={1'b0,b_addr}+{9'd0,vector_bytes};
                y_end<={1'b0,y_addr}+{9'd0,vector_bytes};
                descriptor_valid<=length!=0 && length<=MAX_LEN && length[2:0]==0 && operation<=3'd5 &&
                    (!rope || (length[6:0]==0 && length<=3200 && position<4096)) &&
                    a_addr[3:0]==0 && y_addr[3:0]==0 && (!binary || b_addr[3:0]==0) &&
                    {1'b0,a_addr}>=DDR_BASE && {1'b0,y_addr}>=DDR_BASE &&
                    (!binary || {1'b0,b_addr}>=DDR_BASE);
                state<=VALIDATE;
            end
            if (state==VALIDATE) begin
                if (valid_command) state<=START;
                else begin busy<=0; done<=1; errors<=1; state<=IDLE; end
            end
            // Rejected descriptors retain zero work counters and issue no AXI.
            if (busy && state!=CALCULATE_ENDS && state!=VALIDATE) begin
                cycles<=cycles+1;
                if (core_done) begin core_finished<=1; errors[4:1]<=core_errors; end
                if (wr_done) begin write_finished<=1; errors[6]<=wr_error; write_beats<=wr_beats; end
                case (state)
                    START: if (start_fire) state<=FIRST;
                    FIRST: if (rd_done) begin
                        errors[5]<=errors[5] || rd_error;
                        read_beats<=rd_beats; read_wait<=rd_wait;
                        state<=binary ? SECOND_START : DRAIN;
                    end
                    SECOND_START: if (second_start) state<=SECOND;
                    SECOND: if (rd_done) begin
                        errors[5]<=errors[5] || rd_error;
                        read_beats<=read_beats+rd_beats; read_wait<=read_wait+rd_wait;
                        state<=DRAIN;
                    end
                    DRAIN: if ((core_finished || core_done) && (write_finished || wr_done)) begin
                        busy<=0; done<=1; state<=IDLE;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
