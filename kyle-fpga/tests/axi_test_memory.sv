`timescale 1ns / 1ps
// Test-only queued AXI slave, 512 KiB aliasing storage, deterministic stalls.
// Full addresses are range-checked; the caller checks contents independently.
module axi_test_memory #(
    parameter integer ADDRESS_BITS=15
) (
    input logic clk, resetn,
    input logic [1:0] fault,
    input logic [39:0] araddr,
    input logic [7:0] arlen,
    input logic [2:0] arsize,
    input logic [1:0] arburst,
    input logic [5:0] arid,
    input logic [3:0] arcache,
    input logic [2:0] arprot,
    input logic arlock,
    input logic [3:0] arqos,
    input logic arvalid,
    output logic arready,
    output logic [127:0] rdata,
    output logic [1:0] rresp,
    output logic [5:0] rid,
    output logic rlast, rvalid,
    input logic rready,
    input logic [39:0] awaddr,
    input logic [7:0] awlen,
    input logic [2:0] awsize,
    input logic [1:0] awburst,
    input logic [5:0] awid,
    input logic [3:0] awcache,
    input logic [2:0] awprot,
    input logic awlock,
    input logic [3:0] awqos,
    input logic awvalid,
    output logic awready,
    input logic [127:0] wdata,
    input logic [15:0] wstrb,
    input logic wlast, wvalid,
    output logic wready,
    output logic [1:0] bresp,
    output logic [5:0] bid,
    output logic bvalid,
    input logic bready
);
    import bitnet_board_pkg::*;
    localparam integer MASK=(1<<ADDRESS_BITS)-1;
    logic [127:0] memory [0:MASK];
    logic [39:0] rq_addr [0:63], wq_addr [0:63];
    integer rq_len [0:63], wq_len [0:63];
    integer rh=0, rt=0, rc=0, wh=0, wt=0, wc=0, bc=0;
    integer ri=0, wi=0, accepted_ar=0, accepted_aw=0;
    logic previous_r_fire=0, previous_b_fire=0;
    logic [31:0] rng=32'h2601abcd;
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
                    rdata=memory[((rq_addr[rh]+ri*16)>>4)&MASK];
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
                memory[((wq_addr[wh]+wi*16)>>4)&MASK]=wdata;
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
endmodule
