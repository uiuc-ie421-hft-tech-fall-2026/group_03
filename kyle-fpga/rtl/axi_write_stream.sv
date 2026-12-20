`timescale 1ns / 1ps
// AXI4 writer with independent address, data, and response progress. Commands
// and packet alignment match axi_read_stream. B responses retire outstanding
// transactions; command completion waits for the final response, not WLAST.
module axi_write_stream #(
    parameter integer OUTSTANDING = 8,
    parameter integer BURST_BEATS = 16
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_addr,
    input logic [31:0] cmd_bytes,
    output logic busy, done, error,
    input logic [127:0] data,
    input logic data_valid,
    output logic data_ready,
    input logic data_last,
    output logic [31:0] cycles, beats, address_stalls, data_stalls, response_wait,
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
    localparam integer PTR_W = $clog2(OUTSTANDING);
    logic [39:0] issue_addr;
    logic [27:0] issue_left, send_left;
    logic [PTR_W:0] outstanding, write_pending;
    logic [PTR_W-1:0] head, tail;
    logic [7:0] burst_lengths [0:OUTSTANDING-1];
    logic [7:0] beat_index;
    logic [8:0] next_beats, boundary_beats;
    logic [8:0] prepared_beats;
    logic descriptor_valid;
    logic validation_pending, bad_byte_count;
    wire aw_fire = m_axi_awvalid && m_axi_awready;
    wire w_fire = data_valid && data_ready;
    wire b_fire = m_axi_bvalid && m_axi_bready;
    wire burst_end = beat_index == burst_lengths[head];
    wire [40:0] command_end = {1'b0, issue_addr} + {9'd0, issue_left, 4'd0};
    wire error_event = (w_fire && data_last != (send_left == 1)) ||
                       (b_fire && (m_axi_bresp[1] || m_axi_bid != 0));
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
    assign m_axi_awaddr = issue_addr;
    assign m_axi_awlen = prepared_beats - 1;
    assign m_axi_awsize = 4;
    assign m_axi_awburst = 1;
    assign m_axi_awid = 0;
    assign m_axi_awcache = 4'b0011;
    assign m_axi_awprot = 3'b010;
    assign m_axi_awlock = 0;
    assign m_axi_awqos = 0;
    assign m_axi_awvalid = busy && descriptor_valid && outstanding < OUTSTANDING;
    assign m_axi_wdata = data;
    assign m_axi_wstrb = 16'hffff;
    assign m_axi_wlast = burst_end;
    assign m_axi_wvalid = busy && write_pending != 0 && data_valid;
    assign data_ready = busy && write_pending != 0 && m_axi_wready;
    // Only accept responses for bursts whose complete payload has been sent.
    assign m_axi_bready = busy && outstanding > write_pending;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            busy <= 0; done <= 0; error <= 0;
            issue_addr <= 0; issue_left <= 0; send_left <= 0;
            descriptor_valid <= 0; prepared_beats <= 0;
            validation_pending <= 0; bad_byte_count <= 0;
            outstanding <= 0; write_pending <= 0; head <= 0; tail <= 0; beat_index <= 0;
            cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; response_wait <= 0;
        end else begin
            done <= 0;
            if (cmd_valid && cmd_ready) begin
                error <= 0;
                cycles <= 0; beats <= 0; address_stalls <= 0; data_stalls <= 0; response_wait <= 0;
                head <= 0; tail <= 0; outstanding <= 0; write_pending <= 0; beat_index <= 0;
                issue_addr <= cmd_addr;
                issue_left <= cmd_bytes[31:4]; send_left <= cmd_bytes[31:4];
                descriptor_valid <= 0;
                bad_byte_count <= |cmd_bytes[3:0];
                validation_pending <= 1;
                busy <= 1;
            end
            if (busy) begin
                cycles <= cycles + 1;
                // Validate captured fields in the first descriptor-prep edge.
                // AW/W remain quiescent until the descriptor is accepted.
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
                if (!validation_pending) error <= error || error_event;
                if (m_axi_awvalid && !m_axi_awready) address_stalls <= address_stalls + 1;
                if (m_axi_wvalid && !m_axi_wready) data_stalls <= data_stalls + 1;
                if (outstanding > write_pending && !m_axi_bvalid) response_wait <= response_wait + 1;
                case ({aw_fire, b_fire})
                    2'b10: outstanding <= outstanding + 1;
                    2'b01: outstanding <= outstanding - 1;
                    default: ;
                endcase
                case ({aw_fire, w_fire && burst_end})
                    2'b10: write_pending <= write_pending + 1;
                    2'b01: write_pending <= write_pending - 1;
                    default: ;
                endcase
                if (aw_fire) begin
                    burst_lengths[tail] <= m_axi_awlen;
                    tail <= tail + 1;
                    issue_addr <= issue_addr + {27'd0,prepared_beats,4'd0};
                    issue_left <= issue_left - {19'd0,prepared_beats};
                    descriptor_valid <= 0;
                end
                if (w_fire) begin
                    beats <= beats + 1;
                    send_left <= send_left - 1;
                    if (burst_end) begin head <= head + 1; beat_index <= 0; end
                    else beat_index <= beat_index + 1;
                end
                if (b_fire && issue_left == 0 && outstanding == 1) begin busy <= 0; done <= 1; end
            end
        end
    end
endmodule
