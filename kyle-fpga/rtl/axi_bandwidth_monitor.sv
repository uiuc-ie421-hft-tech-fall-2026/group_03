// Passive counters for the four physical 128-bit HP AXI data interfaces.
// One window starts on start and covers clocks for which active is high.
// Events and window controls are sampled together, then accounted one clock
// later. Final counts settle on the next clock after active falls; the drain
// validity check settles one clock later. Results then hold until next start.
// Each accepted beat
// represents 16 HP-interface bytes; this is not a DDR-controller byte count.
module axi_bandwidth_monitor #(parameter integer PORTS=4) (
    input  logic clk,
    input  logic resetn,
    input  logic start,
    input  logic active,
    input  logic [PORTS-1:0] arvalid,
    input  logic [PORTS-1:0] arready,
    input  logic [PORTS-1:0] rvalid,
    input  logic [PORTS-1:0] rready,
    input  logic [PORTS-1:0] rlast,
    input  logic [PORTS-1:0] wvalid,
    input  logic [PORTS-1:0] wready,
    output logic [31:0] cycles,
    output logic overflow,
    output logic invalid,
    output logic [31:0] read_beats [0:PORTS-1],
    output logic [31:0] write_beats [0:PORTS-1],
    output logic [31:0] read_backpressure [0:PORTS-1],
    output logic [31:0] memory_wait [0:PORTS-1],
    output logic [31:0] ar_stall [0:PORTS-1]
);
    logic active_previous;
    logic start_sampled, active_sampled;
    logic [PORTS-1:0] ar_fire_sampled, rvalid_sampled, r_fire_sampled;
    logic [PORTS-1:0] rlast_fire_sampled, w_fire_sampled;
    logic [PORTS-1:0] read_backpressure_sampled, ar_stall_sampled;
    // Every physical HP read source uses axi_read_stream with at most eight
    // outstanding bursts. 8 bits leaves ample room for malformed traffic
    // while avoiding a 32-bit carry chain on the observed AR/RLAST path.
    logic [7:0] outstanding [0:PORTS-1];

    function automatic [31:0] saturated_increment(input logic [31:0] value);
        saturated_increment = value == 32'hffffffff ? value : value + 32'd1;
    endfunction

    always_ff @(posedge clk) begin
        if (!resetn) begin
            start_sampled <= 1'b0;
            active_sampled <= 1'b0;
            ar_fire_sampled <= '0;
            rvalid_sampled <= '0;
            r_fire_sampled <= '0;
            rlast_fire_sampled <= '0;
            w_fire_sampled <= '0;
            read_backpressure_sampled <= '0;
            ar_stall_sampled <= '0;
            active_previous <= 1'b0;
            cycles <= 32'd0;
            overflow <= 1'b0;
            invalid <= 1'b0;
            for (integer p=0; p<PORTS; p=p+1) begin
                read_beats[p] <= 32'd0;
                write_beats[p] <= 32'd0;
                read_backpressure[p] <= 32'd0;
                memory_wait[p] <= 32'd0;
                ar_stall[p] <= 32'd0;
                outstanding[p] <= 8'd0;
            end
        end else begin
            start_sampled <= start;
            active_sampled <= active;
            ar_fire_sampled <= arvalid & arready;
            rvalid_sampled <= rvalid;
            r_fire_sampled <= rvalid & rready;
            rlast_fire_sampled <= rvalid & rready & rlast;
            w_fire_sampled <= wvalid & wready;
            read_backpressure_sampled <= rvalid & ~rready;
            ar_stall_sampled <= arvalid & ~arready;
            active_previous <= active_sampled;
            if (start_sampled) begin
                active_previous <= 1'b0;
                cycles <= 32'd0;
                overflow <= 1'b0;
                invalid <= 1'b0;
                for (integer p=0; p<PORTS; p=p+1) begin
                    read_beats[p] <= 32'd0;
                    write_beats[p] <= 32'd0;
                    read_backpressure[p] <= 32'd0;
                    memory_wait[p] <= 32'd0;
                    ar_stall[p] <= 32'd0;
                    outstanding[p] <= 8'd0;
                end
            end else if (active_sampled) begin
                cycles <= saturated_increment(cycles);
                if (cycles == 32'hffffffff) overflow <= 1'b1;
                for (integer p=0; p<PORTS; p=p+1) begin : count_port
                    if (rvalid_sampled[p] && outstanding[p] == 0 && !ar_fire_sampled[p])
                        invalid <= 1'b1;
                    if (r_fire_sampled[p]) begin
                        read_beats[p] <= saturated_increment(read_beats[p]);
                        if (read_beats[p] == 32'hffffffff) overflow <= 1'b1;
                    end
                    if (w_fire_sampled[p]) begin
                        write_beats[p] <= saturated_increment(write_beats[p]);
                        if (write_beats[p] == 32'hffffffff) overflow <= 1'b1;
                    end
                    if (read_backpressure_sampled[p]) begin
                        read_backpressure[p] <= saturated_increment(read_backpressure[p]);
                        if (read_backpressure[p] == 32'hffffffff) overflow <= 1'b1;
                    end
                    if (!rvalid_sampled[p] && outstanding[p] != 0) begin
                        memory_wait[p] <= saturated_increment(memory_wait[p]);
                        if (memory_wait[p] == 32'hffffffff) overflow <= 1'b1;
                    end
                    if (ar_stall_sampled[p]) begin
                        ar_stall[p] <= saturated_increment(ar_stall[p]);
                        if (ar_stall[p] == 32'hffffffff) overflow <= 1'b1;
                    end
                    // Paired AR/RLAST handshakes leave the burst count unchanged.
                    if (ar_fire_sampled[p] && !rlast_fire_sampled[p]) begin
                        if (outstanding[p] == 8'hff) begin
                            overflow <= 1'b1;
                            invalid <= 1'b1;
                        end else outstanding[p] <= outstanding[p] + 8'd1;
                    end else if (rlast_fire_sampled[p] && !ar_fire_sampled[p]) begin
                        if (outstanding[p] == 0) invalid <= 1'b1;
                        else outstanding[p] <= outstanding[p] - 8'd1;
                    end
                end
            end else if (active_previous) begin
                // A completed command must have drained its read transactions.
                for (integer p=0; p<PORTS; p=p+1)
                    if (outstanding[p] != 0) invalid <= 1'b1;
            end
        end
    end
endmodule
