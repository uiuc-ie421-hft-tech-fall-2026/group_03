`timescale 1ns / 1ps
// Exact two-pass LM head at PORTS lanes (tools/sim_lm_head_two_pass.py).
// Each case loads a TOTAL_ROWS table (contiguous BF16, per-channel BF16 and
// int8 slices) and a hidden vector, then runs the command twice: with logit
// capture (the plain BF16 path, every logit checked) and without (two-pass).
// Both must return the expected BF16 argmax, lowest row on ties.
module lm_head_two_pass_tb #(parameter integer PORTS=16, CHANNEL_ROWS=80, CAND=64, HB=24, MACW=16);
    import bitnet_board_pkg::*;
    localparam integer TOTAL_ROWS=PORTS*CHANNEL_ROWS;
    localparam logic [39:0] CH_TABLE=40'h801000000, CH_STRIDE=40'h100000, INT8=40'h801080000;
    localparam logic [39:0] X=40'(SCRATCH_BASE+41'h11000), Y=40'(SCRATCH_BASE+41'h31000);
    localparam integer ADDRESS_BITS=22, MASK=(1<<ADDRESS_BITS)-1;
    localparam integer FILE_BEATS=320+TOTAL_ROWS*(320+161);
    logic clk=0, resetn=0;
    always #5 clk=!clk;
    logic cmd_valid=0, cmd_ready, cmd_capture=0, ack=0, busy, done;
    logic [31:0] cmd_first_row=0, cmd_rows=0, selected_token, completed_rows, cycles, read_beats, write_beats;
    logic [15:0] selected_logit;
    logic [3:0] errors;
    logic [2:0] engine_errors;
    logic [39:0] m_axi_araddr [PORTS]; logic [7:0] m_axi_arlen [PORTS]; logic [2:0] m_axi_arsize [PORTS];
    logic [1:0] m_axi_arburst [PORTS]; logic [5:0] m_axi_arid [PORTS]; logic [3:0] m_axi_arcache [PORTS];
    logic [2:0] m_axi_arprot [PORTS]; logic m_axi_arlock [PORTS]; logic [3:0] m_axi_arqos [PORTS];
    logic m_axi_arvalid [PORTS], m_axi_arready [PORTS];
    logic [127:0] m_axi_rdata [PORTS]; logic [1:0] m_axi_rresp [PORTS]; logic [5:0] m_axi_rid [PORTS];
    logic m_axi_rlast [PORTS], m_axi_rvalid [PORTS], m_axi_rready [PORTS];
    logic [39:0] m_axi_awaddr [PORTS]; logic [7:0] m_axi_awlen [PORTS]; logic [2:0] m_axi_awsize [PORTS];
    logic [1:0] m_axi_awburst [PORTS]; logic [5:0] m_axi_awid [PORTS]; logic [3:0] m_axi_awcache [PORTS];
    logic [2:0] m_axi_awprot [PORTS]; logic m_axi_awlock [PORTS]; logic [3:0] m_axi_awqos [PORTS];
    logic m_axi_awvalid [PORTS], m_axi_awready [PORTS];
    logic [127:0] m_axi_wdata [PORTS]; logic [15:0] m_axi_wstrb [PORTS];
    logic m_axi_wlast [PORTS], m_axi_wvalid [PORTS], m_axi_wready [PORTS];
    logic [1:0] m_axi_bresp [PORTS]; logic [5:0] m_axi_bid [PORTS]; logic m_axi_bvalid [PORTS], m_axi_bready [PORTS];

    lm_head_parallel_dma #(.PORTS(PORTS),.CHANNEL_TABLE(CH_TABLE),.CHANNEL_STRIDE(CH_STRIDE),
                           .CHANNEL_ROWS(CHANNEL_ROWS),.INT8_TABLE(INT8),.CAND(CAND),.HB(HB),.MACW(MACW)) dut (.*,
        .cmd_hidden_addr(X),.cmd_logits_addr(Y));

    logic [PORTS-1:0] [39:0] b_araddr, b_awaddr; logic [PORTS-1:0] [7:0] b_arlen, b_awlen;
    logic [PORTS-1:0] [2:0] b_arsize, b_awsize, b_arprot, b_awprot; logic [PORTS-1:0] [1:0] b_arburst, b_awburst, b_rresp, b_bresp;
    logic [PORTS-1:0] [5:0] b_arid, b_awid, b_rid, b_bid; logic [PORTS-1:0] [3:0] b_arcache, b_awcache, b_arqos, b_awqos;
    logic [PORTS-1:0] b_arlock, b_awlock, b_arvalid, b_arready, b_rlast, b_rvalid, b_rready, b_awvalid, b_awready;
    logic [PORTS-1:0] [127:0] b_rdata, b_wdata; logic [PORTS-1:0] [15:0] b_wstrb;
    logic [PORTS-1:0] b_wlast, b_wvalid, b_wready, b_bvalid, b_bready;
    for (genvar i=0;i<PORTS;i++) begin : wire_bus
        assign b_araddr[i]=m_axi_araddr[i]; assign b_arlen[i]=m_axi_arlen[i]; assign b_arsize[i]=m_axi_arsize[i];
        assign b_arburst[i]=m_axi_arburst[i]; assign b_arid[i]=m_axi_arid[i]; assign b_arcache[i]=m_axi_arcache[i];
        assign b_arprot[i]=m_axi_arprot[i]; assign b_arlock[i]=m_axi_arlock[i]; assign b_arqos[i]=m_axi_arqos[i];
        assign b_arvalid[i]=m_axi_arvalid[i]; assign m_axi_arready[i]=b_arready[i];
        assign m_axi_rdata[i]=b_rdata[i]; assign m_axi_rresp[i]=b_rresp[i]; assign m_axi_rid[i]=b_rid[i];
        assign m_axi_rlast[i]=b_rlast[i]; assign m_axi_rvalid[i]=b_rvalid[i]; assign b_rready[i]=m_axi_rready[i];
        assign b_awaddr[i]=m_axi_awaddr[i]; assign b_awlen[i]=m_axi_awlen[i]; assign b_awsize[i]=m_axi_awsize[i];
        assign b_awburst[i]=m_axi_awburst[i]; assign b_awid[i]=m_axi_awid[i]; assign b_awcache[i]=m_axi_awcache[i];
        assign b_awprot[i]=m_axi_awprot[i]; assign b_awlock[i]=m_axi_awlock[i]; assign b_awqos[i]=m_axi_awqos[i];
        assign b_awvalid[i]=m_axi_awvalid[i]; assign m_axi_awready[i]=b_awready[i];
        assign b_wdata[i]=m_axi_wdata[i]; assign b_wstrb[i]=m_axi_wstrb[i]; assign b_wlast[i]=m_axi_wlast[i];
        assign b_wvalid[i]=m_axi_wvalid[i]; assign m_axi_wready[i]=b_wready[i];
        assign m_axi_bresp[i]=b_bresp[i]; assign m_axi_bid[i]=b_bid[i]; assign m_axi_bvalid[i]=b_bvalid[i];
        assign b_bready[i]=m_axi_bready[i];
    end
    axi_multiport_test_memory #(.PORTS(PORTS),.ADDRESS_BITS(ADDRESS_BITS)) mem (
        .clk(clk),.resetn(resetn),.fault(2'b00),
        .bus_araddr(b_araddr),.bus_arlen(b_arlen),.bus_arsize(b_arsize),.bus_arburst(b_arburst),.bus_arid(b_arid),
        .bus_arcache(b_arcache),.bus_arprot(b_arprot),.bus_arlock(b_arlock),.bus_arqos(b_arqos),
        .bus_arvalid(b_arvalid),.bus_arready(b_arready),.bus_rdata(b_rdata),.bus_rresp(b_rresp),.bus_rid(b_rid),
        .bus_rlast(b_rlast),.bus_rvalid(b_rvalid),.bus_rready(b_rready),
        .bus_awaddr(b_awaddr),.bus_awlen(b_awlen),.bus_awsize(b_awsize),.bus_awburst(b_awburst),.bus_awid(b_awid),
        .bus_awcache(b_awcache),.bus_awprot(b_awprot),.bus_awlock(b_awlock),.bus_awqos(b_awqos),
        .bus_awvalid(b_awvalid),.bus_awready(b_awready),.bus_wdata(b_wdata),.bus_wstrb(b_wstrb),
        .bus_wlast(b_wlast),.bus_wvalid(b_wvalid),.bus_wready(b_wready),
        .bus_bresp(b_bresp),.bus_bid(b_bid),.bus_bvalid(b_bvalid),.bus_bready(b_bready));

    logic [127:0] image [0:FILE_BEATS-1];
    function automatic integer beat(input logic [39:0] address); return (address>>4)&MASK; endfunction
    task automatic load_case(input string path);
        integer fd, got;
        fd=$fopen(path,"rb"); if(!fd) $fatal(1,"missing %s",path);
        got=$fread(image,fd); $fclose(fd);
        if (got!=FILE_BEATS*16) $fatal(1,"%s: %0d bytes, expected %0d",path,got,FILE_BEATS*16);
        for (integer i=0;i<320;i++) mem.memory[beat(X)+i]=image[i];
        for (integer r=0;r<TOTAL_ROWS;r++) begin
            integer lane, local_row;
            lane=r/CHANNEL_ROWS; local_row=r%CHANNEL_ROWS;
            for (integer k=0;k<320;k++) begin
                mem.memory[beat(40'(DDR_BASE)+40'h1000+40'(r)*5120)+k]=image[320+r*320+k];
                mem.memory[beat(CH_TABLE+40'(lane)*CH_STRIDE+40'(local_row)*5120)+k]=image[320+r*320+k];
            end
            for (integer k=0;k<161;k++)
                mem.memory[beat(INT8+40'(lane)*CH_STRIDE+40'(local_row)*2576)+k]=image[320+TOTAL_ROWS*320+r*161+k];
        end
    endtask
    task automatic run(input logic capture, input integer first, n, output integer took);
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"not ready");
        cmd_valid=1; cmd_capture=capture; cmd_first_row=first; cmd_rows=n;
        @(negedge clk); #1; cmd_valid=0;
        wait(done); @(negedge clk); #1; took=cycles;
        ack=1; @(negedge clk); #1; ack=0;
    endtask
    integer fd, ncases, parsed, first, n, expect_token, two_cycles, bf16_cycles, total_two=0, total_bf16=0;
    integer kept, rescored, peak, overflow, invalid, two_lanes, max_peak=0, overflows=0, fallbacks=0;
    logic [15:0] expect_logit;
    string name, path;
    initial begin
        repeat(5) @(negedge clk); resetn=1;
        fd=$fopen("cases.txt","r"); if(!fd) $fatal(1,"missing cases.txt");
        parsed=$fscanf(fd,"%d",ncases);
        for (integer c=0;c<ncases;c++) begin
            parsed=$fscanf(fd,"%s %s %d %d %h %h",name,path,first,n,expect_token,expect_logit);
            if (parsed!=6) $fatal(1,"bad case line %0d",c);
            if (c==0 || path!="-") load_case(path);
            run(1,first,n,bf16_cycles);
            if (errors!=0 || selected_token!==expect_token || selected_logit!==expect_logit)
                $fatal(1,"%s BF16: errors %h token %0d logit %h, expected %0d %h",name,errors,selected_token,selected_logit,expect_token,expect_logit);
            if (completed_rows!==n) $fatal(1,"%s BF16 completed_rows %0d",name,completed_rows);
            kept=0; rescored=0; peak=0; overflow=0; invalid=0; two_lanes=0;
            run(0,first,n,two_cycles);
            if (errors!=0 || selected_token!==expect_token || selected_logit!==expect_logit)
                $fatal(1,"%s TWO-PASS: errors %h token %0d logit %h, expected %0d %h",name,errors,selected_token,selected_logit,expect_token,expect_logit);
            if (completed_rows!==n) $fatal(1,"%s two-pass completed_rows %0d",name,completed_rows);
            if (peak>max_peak) max_peak=peak;
            overflows+=overflow; fallbacks+=overflow+invalid;
            total_two+=two_cycles; total_bf16+=bf16_cycles;
            $display("CASE: %s first=%0d rows=%0d token=%0d logit=%h bf16_cycles=%0d two_pass_cycles=%0d two_pass_lanes=%0d kept=%0d rescored=%0d peak=%0d overflow_lanes=%0d invalid_lanes=%0d",
                     name,first,n,selected_token,selected_logit,bf16_cycles,two_cycles,two_lanes,kept,rescored,peak,overflow,invalid);
        end
        $display("PASS: %0d two-pass LM-head cases at %0d lanes, CAND=%0d HB=%0d MACW=%0d, all argmax exact (max peak %0d, %0d overflow lanes)",
                 ncases,PORTS,CAND,HB,MACW,max_peak,overflows);
        $finish;
    end
    for (genvar i=0;i<PORTS;i++) begin : stats
        always @(posedge clk) if (dut.two_pass.lane2[i].dma.state==dut.two_pass.lane2[i].dma.FINISH) begin
            if (dut.two_pass.lane2[i].dma.stat_two_pass) begin
                two_lanes++;
                kept+=dut.two_pass.lane2[i].dma.stat_kept; rescored+=dut.two_pass.lane2[i].dma.stat_rescored;
                if (dut.two_pass.lane2[i].dma.stat_peak>peak) peak=dut.two_pass.lane2[i].dma.stat_peak;
                overflow+=dut.two_pass.lane2[i].dma.stat_overflow; invalid+=dut.two_pass.lane2[i].dma.stat_invalid;
            end
        end
    end
    initial begin #2000000000; $fatal(1,"watchdog"); end
endmodule
