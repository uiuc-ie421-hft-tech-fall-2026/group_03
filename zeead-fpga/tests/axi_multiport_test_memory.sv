`timescale 1ns / 1ps
// Test-only independent AXI queues with one shared memory backing store.
// BANK_BITS=0 (default): one 2^ADDRESS_BITS-beat array, unchanged behaviour.
// BANK_BITS>0: two 2^BANK_BITS-beat banks (ADDRESS_BITS must be BANK_BITS+1),
// selected by beat-address bit BANK_BITS. xsim silently wraps a single array
// above 2^27 beats (2 GB), so a 4 GB memory must be two banks. The upper bank
// (memory_hi) is 2-state: it is meant for $fread images only, and reads of
// never-written upper addresses return 0, not X.
module axi_multiport_test_memory #(parameter integer PORTS=4, ADDRESS_BITS=22, BANK_BITS=0) (
    input logic clk,resetn,
    input logic [1:0] fault,
    input logic [PORTS-1:0] [39:0] bus_araddr,
    input logic [PORTS-1:0] [7:0] bus_arlen,
    input logic [PORTS-1:0] [2:0] bus_arsize,
    input logic [PORTS-1:0] [1:0] bus_arburst,
    input logic [PORTS-1:0] [5:0] bus_arid,
    input logic [PORTS-1:0] [3:0] bus_arcache,
    input logic [PORTS-1:0] [2:0] bus_arprot,
    input logic [PORTS-1:0] bus_arlock,
    input logic [PORTS-1:0] [3:0] bus_arqos,
    input logic [PORTS-1:0] bus_arvalid,
    output logic [PORTS-1:0] bus_arready,
    output logic [PORTS-1:0] [127:0] bus_rdata,
    output logic [PORTS-1:0] [1:0] bus_rresp,
    output logic [PORTS-1:0] [5:0] bus_rid,
    output logic [PORTS-1:0] bus_rlast,
    output logic [PORTS-1:0] bus_rvalid,
    input logic [PORTS-1:0] bus_rready,
    input logic [PORTS-1:0] [39:0] bus_awaddr,
    input logic [PORTS-1:0] [7:0] bus_awlen,
    input logic [PORTS-1:0] [2:0] bus_awsize,
    input logic [PORTS-1:0] [1:0] bus_awburst,
    input logic [PORTS-1:0] [5:0] bus_awid,
    input logic [PORTS-1:0] [3:0] bus_awcache,
    input logic [PORTS-1:0] [2:0] bus_awprot,
    input logic [PORTS-1:0] bus_awlock,
    input logic [PORTS-1:0] [3:0] bus_awqos,
    input logic [PORTS-1:0] bus_awvalid,
    output logic [PORTS-1:0] bus_awready,
    input logic [PORTS-1:0] [127:0] bus_wdata,
    input logic [PORTS-1:0] [15:0] bus_wstrb,
    input logic [PORTS-1:0] bus_wlast,
    input logic [PORTS-1:0] bus_wvalid,
    output logic [PORTS-1:0] bus_wready,
    output logic [PORTS-1:0] [1:0] bus_bresp,
    output logic [PORTS-1:0] [5:0] bus_bid,
    output logic [PORTS-1:0] bus_bvalid,
    input logic [PORTS-1:0] bus_bready
);
    import bitnet_board_pkg::*;
    localparam integer MASK=(1<<ADDRESS_BITS)-1;
    localparam integer BANK_MASK=BANK_BITS>0 ? (1<<BANK_BITS)-1 : 0;
    logic [127:0] memory[0:BANK_BITS>0 ? BANK_MASK : MASK];
    bit [127:0] memory_hi[0:BANK_MASK];
    initial if(BANK_BITS!=0 && (BANK_BITS<1 || BANK_BITS>27 || ADDRESS_BITS!=BANK_BITS+1))
        $fatal(1,"axi_multiport_test_memory: BANK_BITS=%0d needs ADDRESS_BITS=BANK_BITS+1 (got %0d) and at most 27",
               BANK_BITS,ADDRESS_BITS);
    // Banked access by byte address (BANK_BITS>0 only). Also used by testbench load checks.
    function automatic logic [127:0] peek(input logic [39:0] address);
        logic [39:0] beat;
        beat=(address>>4)&MASK;
        return beat[BANK_BITS] ? memory_hi[beat&BANK_MASK] : memory[beat&BANK_MASK];
    endfunction
    function automatic void poke(input logic [39:0] address,input logic [127:0] data);
        logic [39:0] beat;
        beat=(address>>4)&MASK;
        if(beat[BANK_BITS]) memory_hi[beat&BANK_MASK]=data;
        else memory[beat&BANK_MASK]=data;
    endfunction
    integer rc,wc,bc,accepted_ar,accepted_aw;
    wire [31:0] port_rc[PORTS],port_wc[PORTS],port_bc[PORTS],port_ar[PORTS],port_aw[PORTS];
    always_comb begin
        rc=0;wc=0;bc=0;accepted_ar=0;accepted_aw=0;
        for(integer i=0;i<PORTS;i++) begin
            rc+=port_rc[i];wc+=port_wc[i];bc+=port_bc[i];accepted_ar+=port_ar[i];accepted_aw+=port_aw[i];
        end
    end
    for(genvar p=0;p<PORTS;p++) begin : port
        wire [39:0] araddr=bus_araddr[p];
        wire [7:0] arlen=bus_arlen[p];
        wire [2:0] arsize=bus_arsize[p];
        wire [1:0] arburst=bus_arburst[p];
        wire [5:0] arid=bus_arid[p];
        wire [3:0] arcache=bus_arcache[p];
        wire [2:0] arprot=bus_arprot[p];
        wire arlock=bus_arlock[p];
        wire [3:0] arqos=bus_arqos[p];
        wire arvalid=bus_arvalid[p];
        logic arready;
        assign bus_arready[p]=arready;
        logic [127:0] rdata;
        assign bus_rdata[p]=rdata;
        logic [1:0] rresp;
        assign bus_rresp[p]=rresp;
        logic [5:0] rid;
        assign bus_rid[p]=rid;
        logic rlast;
        assign bus_rlast[p]=rlast;
        logic rvalid;
        assign bus_rvalid[p]=rvalid;
        wire rready=bus_rready[p];
        wire [39:0] awaddr=bus_awaddr[p];
        wire [7:0] awlen=bus_awlen[p];
        wire [2:0] awsize=bus_awsize[p];
        wire [1:0] awburst=bus_awburst[p];
        wire [5:0] awid=bus_awid[p];
        wire [3:0] awcache=bus_awcache[p];
        wire [2:0] awprot=bus_awprot[p];
        wire awlock=bus_awlock[p];
        wire [3:0] awqos=bus_awqos[p];
        wire awvalid=bus_awvalid[p];
        logic awready;
        assign bus_awready[p]=awready;
        wire [127:0] wdata=bus_wdata[p];
        wire [15:0] wstrb=bus_wstrb[p];
        wire wlast=bus_wlast[p];
        wire wvalid=bus_wvalid[p];
        logic wready;
        assign bus_wready[p]=wready;
        logic [1:0] bresp;
        assign bus_bresp[p]=bresp;
        logic [5:0] bid;
        assign bus_bid[p]=bid;
        logic bvalid;
        assign bus_bvalid[p]=bvalid;
        wire bready=bus_bready[p];
    logic [39:0] rq_addr [0:63], wq_addr [0:63];
    integer rq_len [0:63], wq_len [0:63];
    integer rh=0, rt=0, rc=0, wh=0, wt=0, wc=0, bc=0;
    integer ri=0, wi=0, accepted_ar=0, accepted_aw=0;
    logic previous_r_fire=0, previous_b_fire=0;
    logic [31:0] rng=32'h2601abcd ^ (32'(p)*32'h9e3779b9);
    logic ar_stalled=0, aw_stalled=0, w_stalled=0;
    logic [47:0] held_ar, held_aw;
    logic [144:0] held_w;
    always @(negedge clk) begin
        if (!resetn) begin
            arready=0; awready=0; wready=0; rvalid=0; bvalid=0;
            rdata=0; rresp=0; rid=0; rlast=0; bresp=0; bid=0;
        end else begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            arready=rc<32 && rng[3:0]<11;
            awready=wc<32 && rng[7:4]<10;
            wready=wc>0 && rng[11:8]<9;
            if (!rvalid || previous_r_fire) begin
                rvalid=rc>0 && rng[19:16]<11;
                if (rc>0) begin
                    if (BANK_BITS==0) rdata=memory[((rq_addr[rh]+ri*16)>>4)&MASK];
                    else rdata=peek(rq_addr[rh]+ri*16);
                    rlast=(ri==rq_len[rh]) ^ (fault==3 && ri==0); rresp=fault==1 ? 2 : 0;
                end
            end
            if (!bvalid || previous_b_fire) begin
                bvalid=bc>0 && rng[23:20]<5;
                bresp=fault==2 ? 2 : 0;
            end
        end
    end
    always @(posedge clk) begin
        if (!resetn) begin
            rh=0; rt=0; rc=0; wh=0; wt=0; wc=0; bc=0; ri=0; wi=0;
            ar_stalled=0; aw_stalled=0; w_stalled=0;
            previous_r_fire=0; previous_b_fire=0;
        end else begin
            if (ar_stalled && (!arvalid || {araddr,arlen} !== held_ar)) $fatal(1,"AR unstable");
            if (aw_stalled && (!awvalid || {awaddr,awlen} !== held_aw)) $fatal(1,"AW unstable");
            if (w_stalled && (!wvalid || {wlast,wstrb,wdata} !== held_w)) $fatal(1,"W unstable");
            ar_stalled=arvalid&&!arready; held_ar={araddr,arlen};
            aw_stalled=awvalid&&!awready; held_aw={awaddr,awlen};
            w_stalled=wvalid&&!wready; held_w={wlast,wstrb,wdata};
            if (arvalid && arready) begin
                if (araddr < DDR_BASE || {1'b0,araddr}+(int'(arlen)+1)*16 > DDR_LIMIT ||
                    araddr[3:0] || arsize!=4 || arburst!=1 || arid ||
                    int'(araddr[11:0])+(int'(arlen)+1)*16>4096) $fatal(1,"Invalid AR");
                rq_addr[rt]=araddr; rq_len[rt]=arlen; rt=(rt+1)%64; rc++; accepted_ar++;
            end
            previous_r_fire=rvalid&&rready;
            if (previous_r_fire) begin
                if (ri==rq_len[rh]) begin rh=(rh+1)%64; ri=0; rc--; end
                else ri++;
            end
            if (awvalid && awready) begin
                if (awaddr < DDR_BASE || {1'b0,awaddr}+(int'(awlen)+1)*16 > DDR_LIMIT ||
                    awaddr[3:0] || awsize!=4 || awburst!=1 || awid ||
                    int'(awaddr[11:0])+(int'(awlen)+1)*16>4096) $fatal(1,"Invalid AW");
                wq_addr[wt]=awaddr; wq_len[wt]=awlen; wt=(wt+1)%64; wc++; accepted_aw++;
            end
            if (wvalid && wready) begin
                if (!wc || wstrb!==16'hffff || wlast!==(wi==wq_len[wh])) $fatal(1,"Invalid W");
                if (BANK_BITS==0) memory[((wq_addr[wh]+wi*16)>>4)&MASK]=wdata;
                else poke(wq_addr[wh]+wi*16,wdata);
                if (wlast) begin wh=(wh+1)%64; wi=0; wc--; bc++; end
                else wi++;
            end
            previous_b_fire=bvalid&&bready;
            if (previous_b_fire) begin
                if (!bc) $fatal(1,"B without payload");
                bc--;
            end
        end
    end
    assign port_rc[p]=rc;assign port_wc[p]=wc;assign port_bc[p]=bc;
    assign port_ar[p]=accepted_ar;assign port_aw[p]=accepted_aw;
    end
endmodule
