`timescale 1ns / 1ps
// Checks that axi_multiport_test_memory stores every beat it claims to hold, at
// the edges where a silently wrapping array would alias (xsim folds a single
// array above 2^27 beats). Writes a distinct value to each probe beat, then
// reads all of them back. BANK_BITS=0 probes the single-array mode.
// Also round-trips one AXI write and read burst at the top of the upper bank.
module axi_multiport_bank_tb #(parameter integer ADDRESS_BITS=28, BANK_BITS=27);
    logic clk=0; always #5 clk=~clk;
    logic resetn=0;
    logic [0:0] [39:0] araddr=0,awaddr=0;
    logic [0:0] [7:0] arlen=0,awlen=0;
    logic [0:0] arvalid=0,awvalid=0,wvalid=0,wlast=0,arready,awready,wready,rvalid,rlast,bvalid;
    logic [0:0] [127:0] rdata,wdata=0;
    logic [0:0] [1:0] rresp,bresp;
    logic [0:0] [5:0] rid,bid;
    axi_multiport_test_memory #(.PORTS(1),.ADDRESS_BITS(ADDRESS_BITS),.BANK_BITS(BANK_BITS)) memory (
        .clk(clk),.resetn(resetn),.fault(2'b0),
        .bus_araddr(araddr),.bus_arlen(arlen),.bus_arsize(3'd4),.bus_arburst(2'd1),.bus_arid(6'd0),
        .bus_arcache(4'd0),.bus_arprot(3'd0),.bus_arlock(1'b0),.bus_arqos(4'd0),.bus_arvalid(arvalid),
        .bus_arready(arready),.bus_rdata(rdata),.bus_rresp(rresp),.bus_rid(rid),.bus_rlast(rlast),
        .bus_rvalid(rvalid),.bus_rready(1'b1),
        .bus_awaddr(awaddr),.bus_awlen(awlen),.bus_awsize(3'd4),.bus_awburst(2'd1),.bus_awid(6'd0),
        .bus_awcache(4'd0),.bus_awprot(3'd0),.bus_awlock(1'b0),.bus_awqos(4'd0),.bus_awvalid(awvalid),
        .bus_awready(awready),.bus_wdata(wdata),.bus_wstrb(16'hffff),.bus_wlast(wlast),.bus_wvalid(wvalid),
        .bus_wready(wready),.bus_bresp(bresp),.bus_bid(bid),.bus_bvalid(bvalid),.bus_bready(1'b1));
    localparam logic [39:0] TOP=40'(1)<<(ADDRESS_BITS+4);
    logic [39:0] probes[$];
    function automatic logic [127:0] tag(input logic [39:0] a); return {32'hA5A5_0000,a,56'h0,a[31:0]^32'h5a5a5a5a}; endfunction
    function automatic logic [127:0] rd(input logic [39:0] a);
        if(BANK_BITS==0) return memory.memory[(a>>4)&memory.MASK];
        return memory.peek(a);
    endfunction
    task automatic wr(input logic [39:0] a,input logic [127:0] d);
        if(BANK_BITS==0) memory.memory[(a>>4)&memory.MASK]=d;
        else memory.poke(a,d);
    endtask
    integer bad=0;
    initial begin
        for(integer k=20;k<=ADDRESS_BITS+4;k++) begin   // every power of two from 1 MiB to the top
            logic [39:0] e=40'(1)<<k;
            if(e<TOP) probes.push_back(e);
            if(e-16<TOP) probes.push_back(e-16);
        end
        probes.push_back(0);
        foreach(probes[i]) wr(probes[i],tag(probes[i]));
        foreach(probes[i]) if(rd(probes[i])!==tag(probes[i])) begin
            bad++;
            $display("ALIAS: beat at %h reads %h, wrote %h",probes[i],rd(probes[i]),tag(probes[i]));
        end
        $display("PROBES: %0d beats checked, %0d wrong (ADDRESS_BITS=%0d BANK_BITS=%0d, top %h)",
                 probes.size(),bad,ADDRESS_BITS,BANK_BITS,TOP);
        if(bad) $fatal(1,"Test memory aliases");
        // $fread probe: load 4 beats (fread_probe.bin) at 2 GB + 4 KiB, through the same
        // array the testbenches use, and check where they land.
        if(ADDRESS_BITS>=28) begin
            integer fd,n; logic [39:0] at; logic [127:0] prior;
            at=40'h80001000; prior=rd(at-40'h80000000);
            fd=$fopen("fread_probe.bin","rb");
            if(!fd) $fatal(1,"fread_probe.bin missing");
            if(BANK_BITS==0) n=$fread(memory.memory,fd,int'(at>>4),4);
            else n=$fread(memory.memory_hi,fd,int'((at>>4)&memory.BANK_MASK),4);
            $fclose(fd);
            for(integer b=0;b<4;b++)
                $display("FREAD: beat %h reads %h | 2 GB lower (%h) reads %h",at+16*b,rd(at+16*b),at+16*b-40'h80000000,rd(at+16*b-40'h80000000));
            if(rd(at)!==128'h11111111_22222222_33333333_00000000) begin
                $display("FREAD-WRAP: $fread at beat index %h did not land at %h (%0d bytes read)",at>>4,at,n);
                bad++;
            end
            if(rd(at-40'h80000000)!==prior) $display("FREAD-WRAP: it overwrote %h instead",at-40'h80000000);
            if(bad) $fatal(1,"$fread aliases");
        end
        if(BANK_BITS!=0) begin   // AXI path, last 4 beats of the upper bank
            repeat(3) @(negedge clk); resetn=1; @(negedge clk);
            awaddr[0]=TOP-64; awlen[0]=3; awvalid=1;
            do @(posedge clk); while(!awready); @(negedge clk); awvalid=0;
            for(integer b=0;b<4;b++) begin
                wdata[0]={32'hC0DE0000+b,96'h0}; wlast=b==3; wvalid=1;
                do @(posedge clk); while(!wready); @(negedge clk);
            end
            wvalid=0; wlast=0;
            do @(posedge clk); while(!bvalid);
            @(negedge clk); araddr[0]=TOP-64; arlen[0]=3; arvalid=1;
            do @(posedge clk); while(!arready); @(negedge clk); arvalid=0;
            for(integer b=0;b<4;b++) begin
                do @(posedge clk); while(!rvalid);
                if(rdata[0]!=={32'hC0DE0000+b,96'h0}) $fatal(1,"AXI beat %0d read %h",b,rdata[0]);
            end
            if(memory.memory[0]!==tag(0)) $fatal(1,"AXI write at the top disturbed beat 0");
            $display("AXI: 4-beat write and read at %h OK",TOP-64);
        end
        $display("PASS");
        $finish;
    end
endmodule
