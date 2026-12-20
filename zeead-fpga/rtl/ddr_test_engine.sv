`timescale 1ns / 1ps
// Reserved-DDR diagnostic. op=1 checks a pattern, op=2 writes it, op=3 reads
// arbitrary data and computes XOR of all 32-bit words. Pattern word i=seed+i.
// Results/IRQ remain valid until ack or the next command. No internal AXI abort:
// reset requires the fabric to be quiescent or reset together with this block.
module ddr_test_engine #(
    parameter integer OUTSTANDING = 8,
    parameter integer BURST_BEATS = 16
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [1:0] cmd_op,
    input logic [39:0] cmd_addr,
    input logic [31:0] cmd_bytes, cmd_seed,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors, // bit0 invalid command, bit1 AXI, bit2 mismatch
    output logic [31:0] cycles, beats, address_stalls, data_stalls, memory_wait,
    output logic [31:0] mismatches, checksum,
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
    logic [1:0] operation;
    logic [39:0] address;
    logic [31:0] length, word_index;
    logic [31:0] pattern_words [0:3];
    logic rd_start, wr_start, rd_ready, wr_ready, rd_done, wr_done, rd_error, wr_error;
    logic [127:0] rd_data, wr_data;
    logic rd_valid, wr_take;
    logic [31:0] rd_cycles, rd_beats, rd_as, rd_ds, rd_wait;
    logic [31:0] wr_cycles, wr_beats, wr_as, wr_ds, wr_wait;
    wire [40:0] command_end = {1'b0, cmd_addr} + {9'd0, cmd_bytes};
    wire valid_command = cmd_op != 0 && cmd_bytes != 0 && cmd_addr[3:0] == 0 &&
                         cmd_bytes[3:0] == 0 && {1'b0, cmd_addr} >= DDR_BASE &&
                         command_end <= DDR_LIMIT;
    wire transfer = operation == 2 ? wr_take : rd_valid;
    wire finished = operation == 2 ? wr_done : rd_done;
    assign cmd_ready = resetn && !busy;
    always_comb begin
        for (int lane=0; lane<4; lane++) wr_data[lane*32 +: 32] = pattern_words[lane];
    end
    axi_read_stream #(.OUTSTANDING(OUTSTANDING), .BURST_BEATS(BURST_BEATS)) reader (
        .clk(clk), .resetn(resetn), .cmd_valid(rd_start), .cmd_ready(rd_ready),
        .cmd_addr(address), .cmd_bytes(length), .busy(), .done(rd_done), .error(rd_error),
        .data(rd_data), .data_valid(rd_valid), .data_ready(1'b1), .data_last(),
        .cycles(rd_cycles), .beats(rd_beats), .address_stalls(rd_as), .data_stalls(rd_ds), .memory_wait(rd_wait),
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
    axi_write_stream #(.OUTSTANDING(OUTSTANDING), .BURST_BEATS(BURST_BEATS)) writer (
        .clk(clk), .resetn(resetn), .cmd_valid(wr_start), .cmd_ready(wr_ready),
        .cmd_addr(address), .cmd_bytes(length), .busy(), .done(wr_done), .error(wr_error),
        .data(wr_data), .data_valid(busy && operation == 2), .data_ready(wr_take),
        .data_last(word_index == (length >> 2)-4),
        .cycles(wr_cycles), .beats(wr_beats), .address_stalls(wr_as), .data_stalls(wr_ds), .response_wait(wr_wait),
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
            busy <= 0; done <= 0; errors <= 0;
            operation <= 0; address <= 0; length <= 0; word_index <= 0;
            for (int lane=0; lane<4; lane++) pattern_words[lane] <= 0;
            rd_start <= 0; wr_start <= 0;
            cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; memory_wait <= 0;
            mismatches <= 0; checksum <= 0;
        end else begin
            rd_start <= 0; wr_start <= 0;
            if (ack) done <= 0;
            if (cmd_valid && cmd_ready) begin
                operation <= cmd_op; address <= cmd_addr; length <= cmd_bytes;
                for (int lane=0; lane<4; lane++) pattern_words[lane] <= cmd_seed + 32'(lane);
                errors <= 0; done <= 0; word_index <= 0; mismatches <= 0; checksum <= 0;
                cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; memory_wait <= 0;
                if (valid_command) begin
                    busy <= 1;
                    rd_start <= cmd_op != 2;
                    wr_start <= cmd_op == 2;
                end else begin errors <= 1; done <= 1; end
            end
            if (busy) begin
                if (transfer) begin
                    word_index <= word_index + 4;
                    for (int lane=0; lane<4; lane++) pattern_words[lane] <= pattern_words[lane] + 32'd4;
                    if (operation != 2) begin
                        checksum <= checksum ^ rd_data[31:0] ^ rd_data[63:32] ^ rd_data[95:64] ^ rd_data[127:96];
                        if (operation == 1 && rd_data != wr_data) begin
                            mismatches <= mismatches + 1;
                            errors[2] <= 1;
                        end
                    end
                end
                if (finished) begin
                    busy <= 0; done <= 1;
                    errors[1] <= operation == 2 ? wr_error : rd_error;
                    cycles <= operation == 2 ? wr_cycles : rd_cycles;
                    beats <= operation == 2 ? wr_beats : rd_beats;
                    address_stalls <= operation == 2 ? wr_as : rd_as;
                    data_stalls <= operation == 2 ? wr_ds : rd_ds;
                    memory_wait <= operation == 2 ? wr_wait : rd_wait;
                end
            end
        end
    end
endmodule
