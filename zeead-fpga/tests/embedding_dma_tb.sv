`timescale 1ns / 1ps
module embedding_dma_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [31:0] cmd_token=0;
    logic [39:0] cmd_y_addr=0;
    logic [1:0] errors,fault=0;
    logic [6:0] copy_errors,copy_result_errors;
    logic [31:0] cycles;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    embedding_controller dut(.*);
    logic [39:0] m_axi_araddr;
    logic [7:0] m_axi_arlen;
    logic [2:0] m_axi_arsize;
    logic [1:0] m_axi_arburst;
    logic [5:0] m_axi_arid;
    logic [3:0] m_axi_arcache;
    logic [2:0] m_axi_arprot;
    logic m_axi_arlock;
    logic [3:0] m_axi_arqos;
    logic m_axi_arvalid, m_axi_arready;
    logic [127:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    logic [5:0] m_axi_rid;
    logic m_axi_rlast, m_axi_rvalid, m_axi_rready;
    logic [39:0] m_axi_awaddr;
    logic [7:0] m_axi_awlen;
    logic [2:0] m_axi_awsize;
    logic [1:0] m_axi_awburst;
    logic [5:0] m_axi_awid;
    logic [3:0] m_axi_awcache;
    logic [2:0] m_axi_awprot;
    logic m_axi_awlock;
    logic [3:0] m_axi_awqos;
    logic m_axi_awvalid, m_axi_awready;
    logic [127:0] m_axi_wdata;
    logic [15:0] m_axi_wstrb;
    logic m_axi_wlast, m_axi_wvalid, m_axi_wready;
    logic [1:0] m_axi_bresp;
    logic [5:0] m_axi_bid;
    logic m_axi_bvalid, m_axi_bready;
    vector_dma copy_engine(
        .clk(clk),.resetn(resetn),.cmd_valid(copy_cmd_valid),.cmd_ready(copy_cmd_ready),
        .cmd_op(3'd0),.cmd_length(copy_length),.cmd_position(16'd0),.cmd_epsilon(32'd0),
        .cmd_a_addr(copy_src_addr),.cmd_b_addr(40'd0),.cmd_y_addr(copy_dst_addr),
        .ack(copy_ack),.busy(),.done(copy_done),.errors(copy_result_errors),
        .cycles(),.read_beats(),.write_beats(),.read_wait(),.inverse(),.*
    );
    axi_test_memory #(.ADDRESS_BITS(16)) mem(.clk(clk),.resetn(resetn),.fault(fault),.araddr(m_axi_araddr),.arlen(m_axi_arlen),.arsize(m_axi_arsize),.arburst(m_axi_arburst),.arid(m_axi_arid),.arcache(m_axi_arcache),.arprot(m_axi_arprot),.arlock(m_axi_arlock),.arqos(m_axi_arqos),.arvalid(m_axi_arvalid),.arready(m_axi_arready),.rdata(m_axi_rdata),.rresp(m_axi_rresp),.rid(m_axi_rid),.rlast(m_axi_rlast),.rvalid(m_axi_rvalid),.rready(m_axi_rready),.awaddr(m_axi_awaddr),.awlen(m_axi_awlen),.awsize(m_axi_awsize),.awburst(m_axi_awburst),.awid(m_axi_awid),.awcache(m_axi_awcache),.awprot(m_axi_awprot),.awlock(m_axi_awlock),.awqos(m_axi_awqos),.awvalid(m_axi_awvalid),.awready(m_axi_awready),.wdata(m_axi_wdata),.wstrb(m_axi_wstrb),.wlast(m_axi_wlast),.wvalid(m_axi_wvalid),.wready(m_axi_wready),.bresp(m_axi_bresp),.bid(m_axi_bid),.bvalid(m_axi_bvalid),.bready(m_axi_bready));
    localparam integer MASK=(1<<16)-1;
    // Destination follows the generated scratch map (it moved with the radix-3 image).
    localparam logic [39:0] Y=40'(bitnet_board_pkg::SCRATCH_BASE)+40'hff0,
                            LAST_ROW=40'(bitnet_board_pkg::SCRATCH_BASE+bitnet_board_pkg::SCRATCH_BYTES)-40'd5120;
    localparam logic [127:0] CANARY=128'hfedcba98765432100123456789abcdef;
    integer ticks=0,commands=0,reads=0,writes=0,issued=0;
    logic [39:0] expected_src,expected_dst;
    always @(posedge clk) begin
        ticks++;
        if(ticks>2000000) $fatal(1,"Embedding DMA timeout");
        if(resetn && m_axi_rvalid && m_axi_rready) reads++;
        if(resetn && m_axi_wvalid && m_axi_wready) writes++;
        if(copy_cmd_valid && copy_cmd_ready) begin
            if(copy_src_addr!==expected_src || copy_dst_addr!==expected_dst || copy_length!=2560)
                $fatal(1,"Wrong embedding DMA descriptor");
            issued++;
        end
    end
    function automatic logic [127:0] pattern(input integer token,beat);
        logic [127:0] result;
        for(integer e=0;e<8;e++) result[e*16+:16]=(token*71+beat*8+e)^16'hb531;
        return result;
    endfunction
    task automatic run(input integer token,input logic [1:0] inject=0,
                       input logic [39:0] y=Y,input logic reject=0);
        integer rb,wb,ib;
        logic [39:0] src;
        @(negedge clk); #1;
        src=40'h800001000+token*40'd5120;
        // Alias storage is test-only: selected rows must not overlap scratch.
        if(!reject) begin
            for(integer i=-1;i<=320;i++) begin
                if((((src+i*16)>>4)&MASK)>=(((y-16)>>4)&MASK) &&
                   (((src+i*16)>>4)&MASK)<=(((y+5120)>>4)&MASK))
                    $fatal(1,"Test memory source/destination alias");
                mem.memory[((src+i*16)>>4)&MASK]=(i<0 || i==320) ? CANARY : pattern(token,i);
                mem.memory[((y+i*16)>>4)&MASK]=CANARY;
            end
        end
        expected_src=src; expected_dst=y; rb=reads; wb=writes; ib=issued;
        cmd_token=token; cmd_y_addr=y; cmd_valid=1; fault=inject;
        @(negedge clk); #1; cmd_valid=0; cmd_token='1; cmd_y_addr='1;
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==(reject ? 2'd1 : inject!=0 ? 2'd2 : 2'd0) ||
           copy_errors!==(inject==2 ? 7'h40 : inject!=0 ? 7'h20 : 7'd0) ||
           reads-rb!=(reject ? 0 : 320) || writes-wb!=(reject ? 0 : 320) ||
           issued-ib!=(reject ? 0 : 1) || mem.rc || mem.wc || mem.bc || copy_done)
            $fatal(1,"Embedding DMA status/count/drain failure e=%h copy=%h",errors,copy_errors);
        if(!reject) begin
            for(integer i=-1;i<=320;i++) begin
                if(mem.memory[((src+i*16)>>4)&MASK]!==((i<0 || i==320) ? CANARY : pattern(token,i)))
                    $fatal(1,"Embedding changed model bytes");
                if((inject==0 || i<0 || i==320) &&
                   mem.memory[((y+i*16)>>4)&MASK]!==((i<0 || i==320) ? CANARY : pattern(token,i)))
                    $fatal(1,"Embedding output/canary mismatch token=%0d beat=%0d",token,i);
            end
        end
        commands++;
    endtask
    initial begin
        repeat(4) @(negedge clk); #1; resetn=1;
        run(0); run(1); run(2); run(127); run(1024); run(128255);
        run(0,0,LAST_ROW); // last legal scratch row
        for(integer f=1;f<=3;f++) begin run(127,f[1:0]); run(127); end
        run(128256,0,Y,1); run(-1,0,Y,1);
        run(0,0,Y-40'h1000,1); run(0,0,Y+1,1);
        run(0,0,LAST_ROW+40'd16,1); run(0,0,40'h800001000,1);
        $display("PASS: %0d embedding commands",commands); $finish;
    end
endmodule
