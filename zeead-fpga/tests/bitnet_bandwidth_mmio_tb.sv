`timescale 1ns / 1ps
// Bounded top-level check of the physical HP taps and read-only MMIO map.
module bitnet_bandwidth_mmio_tb;
    logic clk=0, resetn=0;
    always #5 clk=~clk;
    logic [15:0] s_axi_araddr=0;
    logic [2:0] s_axi_arprot=0;
    logic s_axi_arvalid=0, s_axi_rready=0;
    wire s_axi_arready, s_axi_rvalid;
    wire [1:0] s_axi_rresp;
    wire [31:0] s_axi_rdata;
    logic m_axi_arready=0,mvm_axi_arready=0,vec_axi_arready=0,attn_axi_arready=0;
    logic m_axi_rvalid=0,mvm_axi_rvalid=0,vec_axi_rvalid=0,attn_axi_rvalid=0;
    logic m_axi_rlast=0,mvm_axi_rlast=0,vec_axi_rlast=0,attn_axi_rlast=0;
    logic attn_axi_wready=1;
    bitnet_control dut (
        .clk(clk),.resetn(resetn),
        .s_axi_awaddr(16'd0),.s_axi_awprot(3'd0),.s_axi_awvalid(1'b0),
        .s_axi_wdata(32'd0),.s_axi_wstrb(4'd0),.s_axi_wvalid(1'b0),.s_axi_bready(1'b1),
        .s_axi_araddr(s_axi_araddr),.s_axi_arprot(s_axi_arprot),.s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),.s_axi_rdata(s_axi_rdata),.s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),.s_axi_rready(s_axi_rready),
        .m_axi_arready(m_axi_arready),.m_axi_rvalid(m_axi_rvalid),.m_axi_rlast(m_axi_rlast),
        .mvm_axi_arready(mvm_axi_arready),.mvm_axi_rvalid(mvm_axi_rvalid),.mvm_axi_rlast(mvm_axi_rlast),
        .vec_axi_arready(vec_axi_arready),.vec_axi_rvalid(vec_axi_rvalid),.vec_axi_rlast(vec_axi_rlast),
        .attn_axi_arready(attn_axi_arready),.attn_axi_rvalid(attn_axi_rvalid),
        .attn_axi_rlast(attn_axi_rlast),.attn_axi_wready(attn_axi_wready)
    );
    task automatic check_reg(input logic [15:0] address,input logic [31:0] value);
        @(negedge clk);
        s_axi_araddr=address; s_axi_arvalid=1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk); s_axi_arvalid=0;
        wait(s_axi_rvalid);
        #1;
        if(s_axi_rresp!==0 || s_axi_rdata!==value)
            $fatal(1,"MMIO %h got %h expected %h resp %h",address,s_axi_rdata,value,s_axi_rresp);
        s_axi_rready=1;
        @(negedge clk); s_axi_rready=0;
    endtask
    initial begin
        repeat(3) @(negedge clk);
        resetn=1;
        check_reg('h0008,32'd65535);
        check_reg('h0900,32'h42575031);
        check_reg('h0904,0);
        force dut.gc_accept=1;
        @(negedge clk); force dut.gc_accept=0;
        force dut.gc_busy=1;
        force dut.m_axi_arvalid=1;
        @(negedge clk); // HP0 ARVALID waits one cycle.
        m_axi_arready=1; mvm_axi_arready=1; vec_axi_arready=1; attn_axi_arready=1;
        force dut.mvm_axi_arvalid=1;
        force dut.vec_axi_arvalid=1;
        force dut.attn_axi_arvalid=1;
        force dut.attn_axi_wvalid=1;
        @(negedge clk); // Four AR and HP3 W handshakes.
        force dut.m_axi_arvalid=0;
        force dut.mvm_axi_arvalid=0;
        force dut.vec_axi_arvalid=0;
        force dut.attn_axi_arvalid=0;
        force dut.attn_axi_wvalid=0;
        m_axi_rvalid=1; mvm_axi_rvalid=1; vec_axi_rvalid=1; attn_axi_rvalid=1;
        m_axi_rlast=1; mvm_axi_rlast=1; vec_axi_rlast=1; attn_axi_rlast=1;
        force dut.m_axi_rready=1;
        force dut.mvm_axi_rready=1;
        force dut.vec_axi_rready=1;
        force dut.attn_axi_rready=1;
        @(negedge clk); // All four bursts drain.
        if(dut.bw_cycles!==2 || dut.bw_reads[0]!==0)
            $fatal(1,"physical R beat was counted before its sampled cycle");
        m_axi_rvalid=0; mvm_axi_rvalid=0; vec_axi_rvalid=0; attn_axi_rvalid=0;
        force dut.gc_busy=0;
        @(negedge clk); // Final sampled active cycle is now accounted.
        if(dut.bw_cycles!==3 || dut.bw_reads[0]!==1)
            $fatal(1,"last active read beat was lost");
        @(negedge clk); // Drain-validity flag has now settled too.
        check_reg('h0904,3);
        check_reg('h0908,0);
        check_reg('h0920,1); check_reg('h0924,0); check_reg('h0930,1);
        check_reg('h0940,1); check_reg('h0960,1); check_reg('h0980,1);
        check_reg('h0984,1); check_reg('h0904,3);
        force dut.gc_accept=1;
        @(negedge clk); force dut.gc_accept=0;
        check_reg('h0904,0); check_reg('h0920,0); check_reg('h0984,0);
        force dut.gc_busy=1;
        force dut.m_axi_arvalid=1;
        @(negedge clk); // Sample one AR without a matching RLAST.
        force dut.gc_busy=0;
        force dut.m_axi_arvalid=0;
        @(negedge clk); // AR is accounted; inactive sample has entered.
        if(dut.bw_cycles!==1 || dut.bw_invalid!==0)
            $fatal(1,"undrained burst flagged before delayed close");
        check_reg('h0908,2); // Earliest normal MMIO read after done sees settled flag.
        $display("PASS: bandwidth HP wiring/window/MMIO");
        $finish;
    end
    initial begin #5000; $fatal(1,"bandwidth MMIO test timeout"); end
endmodule
