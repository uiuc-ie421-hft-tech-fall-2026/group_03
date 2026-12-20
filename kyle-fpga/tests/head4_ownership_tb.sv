`timescale 1ns / 1ps
module head4_ownership_tb;
    logic clk=0, resetn=0;
    logic [39:0] attn_axi_araddr, attn_axi_awaddr;
    logic [127:0] attn_axi_wdata,attn_axi_rdata=128'habcd;
    logic [1:0] attn_axi_rresp=2'b10,attn_axi_bresp=2'b01;
    logic [5:0] attn_axi_rid=6'h2a,attn_axi_bid=6'h15;
    logic attn_axi_rlast=1;
    logic attn_axi_arvalid,attn_axi_awvalid,attn_axi_wvalid,attn_axi_rready,attn_axi_bready;
    logic attn_axi_arready=1,attn_axi_rvalid=1,attn_axi_awready=1,attn_axi_wready=1,attn_axi_bvalid=1;
    bitnet_control #(.MVM_PORTS(4),.SHARED_QUANT(1)) dut(
        .clk(clk),.resetn(resetn),
        .attn_axi_araddr(attn_axi_araddr),.attn_axi_arvalid(attn_axi_arvalid),.attn_axi_arready(attn_axi_arready),
        .attn_axi_rdata(attn_axi_rdata),.attn_axi_rresp(attn_axi_rresp),.attn_axi_rid(attn_axi_rid),
        .attn_axi_rlast(attn_axi_rlast),.attn_axi_rvalid(attn_axi_rvalid),.attn_axi_rready(attn_axi_rready),
        .attn_axi_awaddr(attn_axi_awaddr),.attn_axi_awvalid(attn_axi_awvalid),.attn_axi_awready(attn_axi_awready),
        .attn_axi_wdata(attn_axi_wdata),.attn_axi_wvalid(attn_axi_wvalid),.attn_axi_wready(attn_axi_wready),
        .attn_axi_bresp(attn_axi_bresp),.attn_axi_bid(attn_axi_bid),
        .attn_axi_bvalid(attn_axi_bvalid),.attn_axi_bready(attn_axi_bready)
    );
    initial begin
        force dut.hc_busy=1;
        force dut.mvm_busy=0;
        force dut.hc_axi_araddr = '{default:40'hdead,3:40'h100};
        force dut.hc_axi_arvalid = '{default:1};
        force dut.hc_axi_awaddr = '{default:40'hdead,3:40'h200};
        force dut.hc_axi_awvalid = '{default:1};
        force dut.hc_axi_wdata = '{default:128'hdead,3:128'h1234};
        force dut.hc_axi_wvalid = '{default:1};
        force dut.hc_axi_rready = '{default:1};
        force dut.hc_axi_bready = '{default:1};
        force dut.mv_axi_araddr = '{default:40'hdead,3:40'h300};
        force dut.mv_axi_arvalid = '{default:1};
        force dut.mv_axi_awaddr = '{default:40'hdead,3:40'h400};
        force dut.mv_axi_awvalid = '{default:1};
        force dut.mv_axi_wdata = '{default:128'hdead,3:128'h5678};
        force dut.mv_axi_wvalid = '{default:1};
        force dut.mv_axi_rready = '{default:1};
        force dut.mv_axi_bready = '{default:1};
        force dut.ae_axi_araddr=40'h500;
        force dut.ae_axi_arvalid=1;
        force dut.ae_axi_awaddr=40'h600;
        force dut.ae_axi_awvalid=1;
        force dut.ae_axi_wdata=128'h9abc;
        force dut.ae_axi_wvalid=1;
        force dut.ae_axi_rready=1;
        force dut.ae_axi_bready=1;
        #1;
        if(attn_axi_araddr!==40'h100 || !attn_axi_arvalid || attn_axi_awaddr!==40'h200 || !attn_axi_awvalid ||
           attn_axi_wdata!==128'h1234 || !attn_axi_wvalid || !attn_axi_rready || !attn_axi_bready ||
           dut.hc_axi_arready[3]!==1 || dut.hc_axi_rvalid[3]!==1 || dut.hc_axi_awready[3]!==1 ||
           dut.hc_axi_wready[3]!==1 || dut.hc_axi_bvalid[3]!==1 ||
           dut.hc_axi_rdata[3]!==attn_axi_rdata || dut.hc_axi_rresp[3]!==attn_axi_rresp ||
           dut.hc_axi_rid[3]!==attn_axi_rid || dut.hc_axi_rlast[3]!==attn_axi_rlast ||
           dut.hc_axi_bresp[3]!==attn_axi_bresp || dut.hc_axi_bid[3]!==attn_axi_bid ||
           dut.mv_axi_arready[3]!==0 || dut.ae_axi_arready!==0 || dut.ae_axi_rvalid!==0 || dut.ae_axi_bvalid!==0)
            $fatal(1,"head does not own HP3");
        release dut.hc_busy;
        force dut.hc_busy=0;
        release dut.mvm_busy;
        force dut.mvm_busy=1;
        #1;
        if(attn_axi_araddr!==40'h300 || attn_axi_awaddr!==40'h400 || attn_axi_wdata!==128'h5678 ||
           dut.hc_axi_arready[3]!==0 || dut.mv_axi_arready[3]!==1 || dut.mv_axi_rvalid[3]!==1 ||
           dut.mv_axi_bvalid[3]!==1 || dut.ae_axi_arready!==0)
            $fatal(1,"projection does not regain HP3");
        release dut.mvm_busy;
        force dut.mvm_busy=0;
        #1;
        if(attn_axi_araddr!==40'h500 || attn_axi_awaddr!==40'h600 || attn_axi_wdata!==128'h9abc ||
           dut.hc_axi_arready[3]!==0 || dut.mv_axi_arready[3]!==0 || dut.ae_axi_arready!==1 ||
           dut.ae_axi_rvalid!==1 || dut.ae_axi_bvalid!==1)
            $fatal(1,"attention does not regain HP3");
        $display("PASS: HP3 head/projection/attention ownership");
        $finish;
    end
endmodule
