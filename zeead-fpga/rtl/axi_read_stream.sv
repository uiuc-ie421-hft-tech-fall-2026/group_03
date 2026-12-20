`timescale 1ns / 1ps
// Ordered, ID-zero AXI4 reader. Commands are byte-addressed, 16-byte aligned,
// nonempty, and a multiple of 16 bytes. Bursts never cross a 4 KiB boundary.
// Protocol/response errors are sticky through completion; all issued traffic is
// drained. Reset is only legal when the AXI fabric is also reset or quiescent.
module axi_read_stream #(
    parameter integer OUTSTANDING = 8,
    parameter integer BURST_BEATS = 16,
    // 1: a two-entry skid buffer registers data/valid/last toward the consumer and
    // drives rready from its own count, so neither the consumer's ready nor its
    // distance reaches the AXI channel or the beat counters. Full throughput, one
    // cycle more latency; busy/done wait until the buffer drains. On by default
    // only with BITNET_CHANNEL_READ_SKID (a 225+ MHz U55C option; the kernel does not
    // set it), off (unchanged) otherwise.
`ifdef BITNET_CHANNEL_READ_SKID
    parameter integer OUT_SKID = 1
`else
    parameter integer OUT_SKID = 0
`endif
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_addr,
    input logic [31:0] cmd_bytes,
    output logic busy, done, error,
    output logic [127:0] data,
    output logic data_valid,
    input logic data_ready,
    output logic data_last,
    output logic [31:0] cycles, beats, address_stalls, data_stalls, memory_wait,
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
    output logic m_axi_rready
);
    localparam integer PTR_W = $clog2(OUTSTANDING);
    logic [39:0] issue_addr;
    logic [27:0] issue_left, receive_left;
    logic [PTR_W:0] outstanding;
    logic [PTR_W-1:0] head, tail;
    logic [7:0] burst_lengths [0:OUTSTANDING-1];
    logic [7:0] beat_index;
    logic [8:0] next_beats, boundary_beats;
    logic [8:0] prepared_beats;
    logic descriptor_valid;
    logic validation_pending, bad_byte_count;
    wire ar_fire = m_axi_arvalid && m_axi_arready;
    // Input side of the R channel: what the beat counters see.
    wire in_valid = busy && outstanding != 0 && m_axi_rvalid;
    logic in_ready;
    wire r_fire = in_valid && in_ready;
    logic draining;                 // OUT_SKID: last beat received, buffer not yet empty
    logic [1:0] skid_count;
    logic skid_head;
    logic [127:0] skid_data [0:1];
    logic skid_last [0:1];
    wire burst_end = beat_index == burst_lengths[head];
    // The low byte-count bits are retained as one flag. Valid commands have
    // a multiple-of-16 length, so the captured beat count restores its full
    // byte length for the 40-bit end-address check.
    wire [40:0] command_end = {1'b0, issue_addr} + {9'd0, issue_left, 4'd0};

    initial begin
        if (OUTSTANDING < 2 || (OUTSTANDING & (OUTSTANDING-1)) != 0)
            $fatal(1, "OUTSTANDING must be a power of two >= 2");
        if (BURST_BEATS < 1 || BURST_BEATS > 256)
            $fatal(1, "BURST_BEATS must be in [1,256]");
    end
    always_comb begin
        boundary_beats = 9'd256 - {1'b0, issue_addr[11:4]};
        next_beats = issue_left < BURST_BEATS ? issue_left[8:0] : BURST_BEATS;
        if (next_beats > boundary_beats) next_beats = boundary_beats;
    end
    assign cmd_ready = resetn && !busy;
    assign m_axi_araddr = issue_addr;
    assign m_axi_arlen = prepared_beats - 1;
    assign m_axi_arsize = 4;
    assign m_axi_arburst = 1;
    assign m_axi_arid = 0;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arprot = 3'b010;
    assign m_axi_arlock = 0;
    assign m_axi_arqos = 0;
    assign m_axi_arvalid = busy && descriptor_valid && outstanding < OUTSTANDING;
    if (OUT_SKID == 0) begin : direct
        assign data = m_axi_rdata;
        assign data_valid = in_valid;
        assign data_last = receive_left == 1;
        assign in_ready = data_ready;
    end else begin : skid
        assign data = skid_data[skid_head];
        assign data_valid = skid_count != 0;
        assign data_last = skid_last[skid_head];
        assign in_ready = skid_count != 2'd2;
        wire pop = data_valid && data_ready;
        always_ff @(posedge clk) begin
            if (!resetn || (cmd_valid && cmd_ready)) begin
                skid_count <= 0; skid_head <= 0;
            end else begin
                if (r_fire) begin
                    skid_data[skid_head ^ skid_count[0]] <= m_axi_rdata;
                    skid_last[skid_head ^ skid_count[0]] <= receive_left == 1;
                end
                if (pop) skid_head <= !skid_head;
                skid_count <= skid_count + (r_fire ? 2'd1 : 2'd0) - (pop ? 2'd1 : 2'd0);
            end
        end
    end
    assign m_axi_rready = busy && outstanding != 0 && in_ready;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            busy <= 0; done <= 0; error <= 0; draining <= 0;
            issue_addr <= 0; issue_left <= 0; receive_left <= 0;
            descriptor_valid <= 0; prepared_beats <= 0;
            validation_pending <= 0; bad_byte_count <= 0;
            outstanding <= 0; head <= 0; tail <= 0; beat_index <= 0;
            cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; memory_wait <= 0;
        end else begin
            done <= 0;
            if (cmd_valid && cmd_ready) begin
                error <= 0;
                cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; memory_wait <= 0;
                head <= 0; tail <= 0; outstanding <= 0; beat_index <= 0;
                issue_addr <= cmd_addr;
                issue_left <= cmd_bytes[31:4]; receive_left <= cmd_bytes[31:4];
                descriptor_valid <= 0;
                bad_byte_count <= |cmd_bytes[3:0];
                validation_pending <= 1;
                draining <= 0;
                busy <= 1;
            end
            if (busy) begin
                cycles <= cycles + 1;
                // Validate captured fields while preparing the first burst.
                // No AXI channel can issue until descriptor_valid is set.
                if (validation_pending) begin
                    validation_pending <= 0;
                    if (issue_addr[3:0] != 0 || issue_left == 0 || bad_byte_count ||
                        (command_end[40] && |command_end[39:0])) begin
                        error <= 1; done <= 1; busy <= 0;
                    end else begin
                        prepared_beats <= next_beats;
                        descriptor_valid <= 1;
                    end
                end else if (!descriptor_valid && issue_left != 0) begin
                    prepared_beats <= next_beats;
                    descriptor_valid <= 1;
                end
                if (m_axi_arvalid && !m_axi_arready) address_stalls <= address_stalls + 1;
                if (data_valid && !data_ready) data_stalls <= data_stalls + 1;
                if (OUT_SKID != 0 && draining && skid_count == 0) begin
                    busy <= 0; done <= 1; draining <= 0;
                end
                if (outstanding != 0 && !m_axi_rvalid) memory_wait <= memory_wait + 1;
                case ({ar_fire, r_fire && burst_end})
                    2'b10: outstanding <= outstanding + 1;
                    2'b01: outstanding <= outstanding - 1;
                    default: ;
                endcase
                if (ar_fire) begin
                    burst_lengths[tail] <= m_axi_arlen;
                    tail <= tail + 1;
                    issue_addr <= issue_addr + {27'd0,prepared_beats,4'd0};
                    issue_left <= issue_left - {19'd0,prepared_beats};
                    descriptor_valid <= 0;
                end
                if (r_fire) begin
                    beats <= beats + 1;
                    receive_left <= receive_left - 1;
                    error <= error || m_axi_rresp[1] || m_axi_rid != 0 || m_axi_rlast != burst_end;
                    if (burst_end) begin head <= head + 1; beat_index <= 0; end
                    else beat_index <= beat_index + 1;
                    if (receive_left == 1) begin
                        if (OUT_SKID == 0) begin busy <= 0; done <= 1; end
                        else draining <= 1;
                    end
                end
            end
        end
    end
endmodule
