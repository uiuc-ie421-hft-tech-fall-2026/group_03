`timescale 1ns / 1ps
// An independent queued DDR model. It checks absolute addresses, payload order,
// burst boundaries and AXI signal stability. Storage aliases modulo 512 KiB;
// each command's full 40-bit address is nevertheless checked independently.
module axi_stream_tb;
    parameter integer BURST_BEATS = 16;
    parameter integer OUTSTANDING = 8;
    logic clk = 0;
    always #5 clk = ~clk;
    logic resetn = 0;
    logic [39:0] cmd_addr = 0;
    logic [31:0] cmd_bytes = 0;
    logic rd_cmd = 0, rd_ready, rd_busy, rd_done, rd_error;
    logic wr_cmd = 0, wr_ready, wr_busy, wr_done, wr_error;
    logic [127:0] rd_data, wr_data = 0;
    logic rd_valid, rd_take = 0, rd_last;
    logic wr_valid = 0, wr_take, wr_last = 0;
    logic [31:0] rd_cycles, rd_beats, rd_as, rd_ds, rd_wait;
    logic [31:0] wr_cycles, wr_beats, wr_as, wr_ds, wr_wait;
    logic [39:0] araddr, awaddr;
    logic [7:0] arlen, awlen;
    logic [2:0] arsize, awsize, arprot, awprot;
    logic [1:0] arburst, awburst;
    logic [5:0] arid, awid;
    logic [3:0] arcache, awcache, arqos, awqos;
    logic arlock, awlock, arvalid, awvalid, arready = 0, awready = 0;
    logic [127:0] rdata = 0, wdata;
    logic [15:0] wstrb;
    logic [1:0] rresp = 0, bresp = 0;
    logic [5:0] rid = 0, bid = 0;
    logic rlast = 0, rvalid = 0, rready, wlast, wvalid, wready = 0;
    logic bvalid = 0, bready;

    axi_read_stream #(.BURST_BEATS(BURST_BEATS), .OUTSTANDING(OUTSTANDING)) reader (
        .clk(clk), .resetn(resetn), .cmd_valid(rd_cmd), .cmd_ready(rd_ready),
        .cmd_addr(cmd_addr), .cmd_bytes(cmd_bytes), .busy(rd_busy), .done(rd_done), .error(rd_error),
        .data(rd_data), .data_valid(rd_valid), .data_ready(rd_take), .data_last(rd_last),
        .cycles(rd_cycles), .beats(rd_beats), .address_stalls(rd_as), .data_stalls(rd_ds), .memory_wait(rd_wait),
        .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(arsize), .m_axi_arburst(arburst),
        .m_axi_arid(arid), .m_axi_arcache(arcache), .m_axi_arprot(arprot), .m_axi_arlock(arlock),
        .m_axi_arqos(arqos), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rid(rid), .m_axi_rlast(rlast),
        .m_axi_rvalid(rvalid), .m_axi_rready(rready)
    );
    axi_write_stream #(.BURST_BEATS(BURST_BEATS), .OUTSTANDING(OUTSTANDING)) writer (
        .clk(clk), .resetn(resetn), .cmd_valid(wr_cmd), .cmd_ready(wr_ready),
        .cmd_addr(cmd_addr), .cmd_bytes(cmd_bytes), .busy(wr_busy), .done(wr_done), .error(wr_error),
        .data(wr_data), .data_valid(wr_valid), .data_ready(wr_take), .data_last(wr_last),
        .cycles(wr_cycles), .beats(wr_beats), .address_stalls(wr_as), .data_stalls(wr_ds), .response_wait(wr_wait),
        .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize), .m_axi_awburst(awburst),
        .m_axi_awid(awid), .m_axi_awcache(awcache), .m_axi_awprot(awprot), .m_axi_awlock(awlock),
        .m_axi_awqos(awqos), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(wlast), .m_axi_wvalid(wvalid), .m_axi_wready(wready),
        .m_axi_bresp(bresp), .m_axi_bid(bid), .m_axi_bvalid(bvalid), .m_axi_bready(bready)
    );

    logic [127:0] memory [0:32767];
    logic [39:0] rq_addr [0:63], wq_addr [0:63];
    integer rq_len [0:63], wq_len [0:63];
    integer rh=0, rt=0, rc=0, wh=0, wt=0, wc=0, bc=0;
    integer ri=0, wi=0, source_count=0, sink_count=0, aw_count=0, b_count=0;
    integer max_reads=0, max_writes=0, accepted_ar=0, accepted_aw=0;
    integer fault=0, tests=0, cycle=0;
    logic inject_stalls = 1, producer = 0;
    logic previous_r_fire=0, previous_b_fire=0, previous_source_fire=0;
    logic [31:0] rng = 32'h2601abcd;
    logic [39:0] expected_ar, expected_aw;
    logic [39:0] active_addr;
    logic [31:0] active_bytes;
    logic ar_stalled=0, aw_stalled=0, w_stalled=0;
    logic [47:0] held_ar, held_aw;
    logic [144:0] held_w;

    function automatic [127:0] pattern(input logic [39:0] address);
        pattern[31:0] = address[31:0] ^ 32'ha55a1234;
        pattern[63:32] = address[39:8] + 32'h12345678;
        pattern[95:64] = ~address[31:0];
        pattern[127:96] = address[31:0] * 32'd17 + 32'h89abcdef;
    endfunction

    function automatic integer expected_burst_beats(input logic [39:0] address);
        logic [40:0] remaining_bytes;
        integer remaining,boundary;
        begin
            remaining_bytes=({1'b0,active_addr}+{9'd0,active_bytes})-{1'b0,address};
            remaining=integer'(remaining_bytes[31:4]);
            boundary=256-integer'({1'b0,address[11:4]});
            expected_burst_beats=remaining<BURST_BEATS ? remaining : BURST_BEATS;
            if (expected_burst_beats>boundary) expected_burst_beats=boundary;
        end
    endfunction

    // All model/producer outputs change on falling edges. Once VALID is raised,
    // its payload remains stable until a sampled rising-edge handshake.
    always @(negedge clk) begin
        if (!resetn) begin
            arready=0; awready=0; wready=0; rvalid=0; bvalid=0; wr_valid=0; rd_take=0;
        end else begin
            rng = {rng[30:0], rng[31]^rng[21]^rng[1]^rng[0]};
            arready = rc < 32 && (!inject_stalls || rng[3:0] < 11);
            awready = wc < 32 && (!inject_stalls || rng[7:4] < 10);
            wready = wc > 0 && (!inject_stalls || rng[11:8] < 9);
            rd_take = !inject_stalls || rng[15:12] < 10;
            if (!rvalid || previous_r_fire) begin
                rvalid = rc > 0 && (!inject_stalls || rng[19:16] < 11);
                if (rc > 0) begin
                    rdata = memory[((rq_addr[rh]+ri*16) >> 4) & 32767];
                    rlast = ri == rq_len[rh];
                    if (fault == 3 && sink_count == 2) rlast = !rlast;
                    rresp = fault == 1 && sink_count == 2 ? 2'b10 : 0;
                    rid = fault == 2 && sink_count == 2 ? 1 : 0;
                end
            end
            if (!bvalid || previous_b_fire) begin
                bvalid = bc > 0 && (!inject_stalls || rng[23:20] < 5);
                bresp = fault == 4 && b_count == 0 ? 2'b11 : 0;
                bid = fault == 5 && b_count == 0 ? 1 : 0;
            end
            if (!wr_valid || previous_source_fire) begin
                wr_valid = producer && source_count < active_bytes/16 && (!inject_stalls || rng[27:24] < 12);
                wr_data = pattern(active_addr + source_count*16);
                wr_last = source_count == active_bytes/16-1;
                if (fault == 6 && source_count == 2) wr_last = !wr_last;
            end
        end
    end

    always @(posedge clk) begin
        cycle++;
        if (cycle > 1000000) $fatal(1, "AXI test timeout");
        if (!resetn) begin
            rh=0; rt=0; rc=0; wh=0; wt=0; wc=0; bc=0; ri=0; wi=0;
            ar_stalled=0; aw_stalled=0; w_stalled=0;
            previous_r_fire=0; previous_b_fire=0; previous_source_fire=0;
        end else begin
            if (ar_stalled && (!arvalid || {araddr,arlen} !== held_ar)) $fatal(1, "AR changed under stall");
            if (aw_stalled && (!awvalid || {awaddr,awlen} !== held_aw)) $fatal(1, "AW changed under stall");
            if (w_stalled && (!wvalid || {wlast,wstrb,wdata} !== held_w)) $fatal(1, "W changed under stall");
            ar_stalled=arvalid&&!arready; held_ar={araddr,arlen};
            aw_stalled=awvalid&&!awready; held_aw={awaddr,awlen};
            w_stalled=wvalid&&!wready; held_w={wlast,wstrb,wdata};
            if (arvalid && arready) begin
                if (araddr !== expected_ar || araddr[3:0] || arsize != 4 || arburst != 1 || arid ||
                    arcache != 3 || arprot != 2 || arlock || arqos || arlen >= BURST_BEATS ||
                    int'(araddr[11:0]) + (int'(arlen)+1)*16 > 4096 ||
                    int'(arlen)+1 != expected_burst_beats(expected_ar)) $fatal(1, "Invalid AR request");
                expected_ar += (int'(arlen)+1)*16;
                rq_addr[rt]=araddr; rq_len[rt]=arlen; rt=(rt+1)%64; rc++; accepted_ar++;
                if (rc > max_reads) max_reads=rc;
                if (rc > OUTSTANDING) $fatal(1, "Too many reads outstanding");
            end
            previous_r_fire = rvalid && rready;
            if (previous_r_fire) begin
                if (rd_data !== pattern(active_addr+sink_count*16) || rd_last !== (sink_count == active_bytes/16-1))
                    $fatal(1, "Read payload/last mismatch at beat %0d", sink_count);
                sink_count++;
                if (ri == rq_len[rh]) begin rh=(rh+1)%64; ri=0; rc--; end
                else ri++;
            end
            if (awvalid && awready) begin
                if (awaddr !== expected_aw || awaddr[3:0] || awsize != 4 || awburst != 1 || awid ||
                    awcache != 3 || awprot != 2 || awlock || awqos || awlen >= BURST_BEATS ||
                    int'(awaddr[11:0]) + (int'(awlen)+1)*16 > 4096 ||
                    int'(awlen)+1 != expected_burst_beats(expected_aw)) $fatal(1, "Invalid AW request");
                expected_aw += (int'(awlen)+1)*16;
                wq_addr[wt]=awaddr; wq_len[wt]=awlen; wt=(wt+1)%64; wc++; aw_count++; accepted_aw++;
                if (aw_count-b_count > max_writes) max_writes=aw_count-b_count;
                if (aw_count-b_count > OUTSTANDING) $fatal(1, "Too many writes outstanding");
            end
            previous_source_fire = wr_valid && wr_take;
            if (wvalid && wready) begin
                if (wc == 0 || wstrb !== 16'hffff || wlast !== (wi == wq_len[wh])) $fatal(1, "Invalid W burst");
                if (wdata !== pattern(wq_addr[wh]+wi*16)) $fatal(1, "Write payload out of order");
                memory[((wq_addr[wh]+wi*16) >> 4) & 32767] = wdata;
                source_count++;
                if (wlast) begin wh=(wh+1)%64; wi=0; wc--; bc++; end
                else wi++;
            end
            previous_b_fire = bvalid && bready;
            if (previous_b_fire) begin
                if (bc == 0) $fatal(1, "Response without completed payload");
                bc--; b_count++;
            end
        end
    end

    task automatic setup(input [39:0] address, input [31:0] length, input integer inject);
        @(negedge clk); #1;
        if (rc || wc || bc || rd_busy || wr_busy) $fatal(1, "Previous command not drained");
        cmd_addr=address; cmd_bytes=length; fault=inject;
        active_addr=address; active_bytes=length;
        source_count=0; sink_count=0; aw_count=0; b_count=0;
        expected_ar=address; expected_aw=address;
    endtask
    task automatic read_command(input [39:0] address, input [31:0] length, input integer inject=0);
        setup(address,length,inject);
        for (int i=0; i<length/16; i++) memory[((address+i*16)>>4)&32767]=pattern(address+i*16);
        rd_cmd=1;
        @(negedge clk); #1; rd_cmd=0; cmd_addr='1; cmd_bytes='1;
        wait(rd_done); @(negedge clk); #1;
        if (rd_error !== (inject != 0) || rd_beats != length/16 || sink_count != length/16 || rc)
            $fatal(1, "Read completion mismatch: error=%b beats=%0d", rd_error, rd_beats);
        if (!inject_stalls && BURST_BEATS >= 16 && rd_cycles > length/16+8) $fatal(1, "Read pipeline failed to sustain one beat/cycle");
        tests++;
    endtask
    task automatic write_command(input [39:0] address, input [31:0] length, input integer inject=0);
        setup(address,length,inject);
        for (int i=-1; i<=int'(length/16); i++) memory[((address+i*16)>>4)&32767]='0;
        wr_cmd=1; producer=1;
        @(negedge clk); #1; wr_cmd=0; cmd_addr='1; cmd_bytes='1;
        wait(wr_done); @(negedge clk); #1; producer=0;
        if (wr_error !== (inject != 0) || wr_beats != length/16 || source_count != length/16 || aw_count != b_count || bc || wc)
            $fatal(1, "Write completion mismatch");
        for (int i=0; i<length/16; i++)
            if (memory[((address+i*16)>>4)&32767] !== pattern(address+i*16)) $fatal(1, "DDR write mismatch");
        if (memory[((address-16)>>4)&32767] !== '0 || memory[((address+length)>>4)&32767] !== '0)
            $fatal(1, "Write escaped requested region");
        tests++;
    endtask
    task automatic invalid_command(input [39:0] address, input [31:0] length);
        integer before_ar, before_aw;
        setup(address,length,0);
        before_ar=accepted_ar; before_aw=accepted_aw;
        rd_cmd=1; wr_cmd=1;
        @(negedge clk); #1; rd_cmd=0; wr_cmd=0; cmd_addr='1; cmd_bytes='1;
        if (!rd_busy || !wr_busy || rd_done || wr_done || arvalid || awvalid || wvalid)
            $fatal(1, "Invalid command issued before validation");
        wait(rd_done && wr_done); @(negedge clk); #1;
        if (!rd_error || !wr_error || rd_busy || wr_busy || arvalid || awvalid || wvalid)
            $fatal(1, "Invalid completion rd_error=%b wr_error=%b rd_busy=%b wr_busy=%b AR/AW/W=%b%b%b",
                   rd_error,wr_error,rd_busy,wr_busy,arvalid,awvalid,wvalid);
        repeat(3) @(negedge clk); #1;
        if (accepted_ar != before_ar || accepted_aw != before_aw) $fatal(1, "Invalid command issued AXI traffic");
        tests++;
    endtask

    task automatic concurrent_command;
        logic read_seen, write_seen;
        setup(40'h800020000,8192,0);
        for (int i=0; i<512; i++) memory[((active_addr+i*16)>>4)&32767]=pattern(active_addr+i*16);
        rd_cmd=1; wr_cmd=1; producer=1; read_seen=0; write_seen=0;
        @(negedge clk); #1; rd_cmd=0; wr_cmd=0; cmd_addr='1; cmd_bytes='1;
        while (!read_seen || !write_seen) begin
            @(negedge clk); #1;
            read_seen |= rd_done;
            write_seen |= wr_done;
        end
        producer=0;
        if (rd_error || wr_error || sink_count != 512 || source_count != 512 || rc || wc || bc || aw_count != b_count)
            $fatal(1, "Concurrent read/write command failed");
        tests++;
    endtask

    task automatic reset_in_flight(input logic writing);
        setup(40'h800000000,8192,0);
        for (int i=0; i<512; i++) memory[i]=pattern(active_addr+i*16);
        rd_cmd=!writing; wr_cmd=writing; producer=writing;
        @(negedge clk); #1; rd_cmd=0; wr_cmd=0; cmd_addr='1; cmd_bytes='1;
        repeat(5) @(negedge clk); #1;
        if (!rd_busy && !wr_busy) $fatal(1, "Reset test did not reach an active command");
        resetn=0; producer=0;
        repeat(3) @(negedge clk); #1;
        if (rd_busy || wr_busy || rd_done || wr_done || rd_error || wr_error || arvalid || awvalid || wvalid)
            $fatal(1, "Fabric reset failed to cancel command");
        resetn=1;
        tests++;
    endtask

    initial begin
        repeat(3) @(negedge clk); #1;
        if (rd_ready || wr_ready) $fatal(1, "Command ready during reset");
        resetn=1;
        invalid_command(40'h800000000,0);
        invalid_command(40'h800000001,16);
        invalid_command(40'h800000000,17);
        invalid_command(40'hfffffffff0,32);
        invalid_command(40'hffffffffe0,48);
        foreach (memory[i]) memory[i]=0;
        read_command(40'h800000ff0,16);
        read_command(40'h800000ff0,32);
        read_command(40'h800000f80,8192+48);
        read_command(40'h800010000,65536);
        read_command(40'hfffffffff0,16);
        read_command(40'hffffffffe0,32);
        write_command(40'h800000ff0,16);
        write_command(40'h800000ff0,32);
        write_command(40'h800000f80,8192+48);
        write_command(40'h800010000,65536);
        write_command(40'hfffffffff0,16);
        write_command(40'hffffffffe0,32);
        for (int inject=1; inject<=3; inject++) read_command(40'h800000ff0,1024,inject);
        for (int inject=4; inject<=6; inject++) write_command(40'h800000ff0,1024,inject);
        inject_stalls=0;
        read_command(40'h800000000,8192);
        $display("PROFILE no_stall_read cycles=%0d beats=%0d address_stalls=%0d",rd_cycles,rd_beats,rd_as);
        write_command(40'h800000000,8192);
        $display("PROFILE no_stall_write cycles=%0d beats=%0d address_stalls=%0d",wr_cycles,wr_beats,wr_as);
        inject_stalls=1;
        concurrent_command();
        reset_in_flight(0);
        read_command(40'h800000ff0,512);
        reset_in_flight(1);
        write_command(40'h800000ff0,512);
        if (max_reads < 2 || max_writes < 2) $fatal(1, "Multiple outstanding transactions were not exercised");
        $display("PASS: %0d AXI command tests, BURST_BEATS=%0d OUTSTANDING=%0d; peak read/write=%0d/%0d",
                 tests,BURST_BEATS,OUTSTANDING,max_reads,max_writes);
        $finish;
    end
endmodule
