`timescale 1ns / 1ps
module bitnet_control_tb #(parameter integer GROUP_HEADS=1);
    logic clk = 0;
    always #5 clk = ~clk;
    logic resetn = 0;
    logic [15:0] s_axi_awaddr = 0, s_axi_araddr = 0;
    logic [2:0] s_axi_awprot = 0, s_axi_arprot = 0;
    logic [31:0] s_axi_wdata = 0, s_axi_rdata;
    logic [3:0] s_axi_wstrb = 0;
    logic s_axi_awvalid = 0, s_axi_awready;
    logic s_axi_wvalid = 0, s_axi_wready;
    logic s_axi_bvalid, s_axi_bready = 0;
    logic [1:0] s_axi_bresp, s_axi_rresp;
    logic s_axi_arvalid = 0, s_axi_arready;
    logic s_axi_rvalid, s_axi_rready = 0;
    logic irq;
    logic [39:0] m_axi_araddr;
    logic [7:0] m_axi_arlen;
    logic [2:0] m_axi_arsize;
    logic [1:0] m_axi_arburst;
    logic [5:0] m_axi_arid;
    logic [3:0] m_axi_arcache;
    logic [2:0] m_axi_arprot;
    logic m_axi_arlock;
    logic [3:0] m_axi_arqos;
    logic m_axi_arvalid;
    logic m_axi_arready;
    logic [127:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    logic [5:0] m_axi_rid;
    logic m_axi_rlast, m_axi_rvalid;
    logic m_axi_rready;
    logic [39:0] m_axi_awaddr;
    logic [7:0] m_axi_awlen;
    logic [2:0] m_axi_awsize;
    logic [1:0] m_axi_awburst;
    logic [5:0] m_axi_awid;
    logic [3:0] m_axi_awcache;
    logic [2:0] m_axi_awprot;
    logic m_axi_awlock;
    logic [3:0] m_axi_awqos;
    logic m_axi_awvalid;
    logic m_axi_awready;
    logic [127:0] m_axi_wdata;
    logic [15:0] m_axi_wstrb;
    logic m_axi_wlast, m_axi_wvalid;
    logic m_axi_wready;
    logic [1:0] m_axi_bresp;
    logic [5:0] m_axi_bid;
    logic m_axi_bvalid;
    logic m_axi_bready;
    logic [1:0] memory_fault=0;
    axi_test_memory mem(.clk(clk), .resetn(resetn), .fault(memory_fault), .araddr(m_axi_araddr), .arlen(m_axi_arlen), .arsize(m_axi_arsize), .arburst(m_axi_arburst), .arid(m_axi_arid), .arcache(m_axi_arcache), .arprot(m_axi_arprot), .arlock(m_axi_arlock), .arqos(m_axi_arqos), .arvalid(m_axi_arvalid), .arready(m_axi_arready), .rdata(m_axi_rdata), .rresp(m_axi_rresp), .rid(m_axi_rid), .rlast(m_axi_rlast), .rvalid(m_axi_rvalid), .rready(m_axi_rready), .awaddr(m_axi_awaddr), .awlen(m_axi_awlen), .awsize(m_axi_awsize), .awburst(m_axi_awburst), .awid(m_axi_awid), .awcache(m_axi_awcache), .awprot(m_axi_awprot), .awlock(m_axi_awlock), .awqos(m_axi_awqos), .awvalid(m_axi_awvalid), .awready(m_axi_awready), .wdata(m_axi_wdata), .wstrb(m_axi_wstrb), .wlast(m_axi_wlast), .wvalid(m_axi_wvalid), .wready(m_axi_wready), .bresp(m_axi_bresp), .bid(m_axi_bid), .bvalid(m_axi_bvalid), .bready(m_axi_bready));
    logic [39:0] mvm_axi_araddr;
    logic [7:0] mvm_axi_arlen;
    logic [2:0] mvm_axi_arsize;
    logic [1:0] mvm_axi_arburst;
    logic [5:0] mvm_axi_arid;
    logic [3:0] mvm_axi_arcache;
    logic [2:0] mvm_axi_arprot;
    logic mvm_axi_arlock;
    logic [3:0] mvm_axi_arqos;
    logic mvm_axi_arvalid;
    logic mvm_axi_arready;
    logic [127:0] mvm_axi_rdata;
    logic [1:0] mvm_axi_rresp;
    logic [5:0] mvm_axi_rid;
    logic mvm_axi_rlast, mvm_axi_rvalid;
    logic mvm_axi_rready;
    logic [39:0] mvm_axi_awaddr;
    logic [7:0] mvm_axi_awlen;
    logic [2:0] mvm_axi_awsize;
    logic [1:0] mvm_axi_awburst;
    logic [5:0] mvm_axi_awid;
    logic [3:0] mvm_axi_awcache;
    logic [2:0] mvm_axi_awprot;
    logic mvm_axi_awlock;
    logic [3:0] mvm_axi_awqos;
    logic mvm_axi_awvalid;
    logic mvm_axi_awready;
    logic [127:0] mvm_axi_wdata;
    logic [15:0] mvm_axi_wstrb;
    logic mvm_axi_wlast, mvm_axi_wvalid;
    logic mvm_axi_wready;
    logic [1:0] mvm_axi_bresp;
    logic [5:0] mvm_axi_bid;
    logic mvm_axi_bvalid;
    logic mvm_axi_bready;
    logic [1:0] mvm_memory_fault=0;
    axi_test_memory mvm_mem(.clk(clk), .resetn(resetn), .fault(mvm_memory_fault), .araddr(mvm_axi_araddr), .arlen(mvm_axi_arlen), .arsize(mvm_axi_arsize), .arburst(mvm_axi_arburst), .arid(mvm_axi_arid), .arcache(mvm_axi_arcache), .arprot(mvm_axi_arprot), .arlock(mvm_axi_arlock), .arqos(mvm_axi_arqos), .arvalid(mvm_axi_arvalid), .arready(mvm_axi_arready), .rdata(mvm_axi_rdata), .rresp(mvm_axi_rresp), .rid(mvm_axi_rid), .rlast(mvm_axi_rlast), .rvalid(mvm_axi_rvalid), .rready(mvm_axi_rready), .awaddr(mvm_axi_awaddr), .awlen(mvm_axi_awlen), .awsize(mvm_axi_awsize), .awburst(mvm_axi_awburst), .awid(mvm_axi_awid), .awcache(mvm_axi_awcache), .awprot(mvm_axi_awprot), .awlock(mvm_axi_awlock), .awqos(mvm_axi_awqos), .awvalid(mvm_axi_awvalid), .awready(mvm_axi_awready), .wdata(mvm_axi_wdata), .wstrb(mvm_axi_wstrb), .wlast(mvm_axi_wlast), .wvalid(mvm_axi_wvalid), .wready(mvm_axi_wready), .bresp(mvm_axi_bresp), .bid(mvm_axi_bid), .bvalid(mvm_axi_bvalid), .bready(mvm_axi_bready));
    logic [39:0] vec_axi_araddr;
    logic [7:0] vec_axi_arlen;
    logic [2:0] vec_axi_arsize;
    logic [1:0] vec_axi_arburst;
    logic [5:0] vec_axi_arid;
    logic [3:0] vec_axi_arcache;
    logic [2:0] vec_axi_arprot;
    logic vec_axi_arlock;
    logic [3:0] vec_axi_arqos;
    logic vec_axi_arvalid;
    logic vec_axi_arready;
    logic [127:0] vec_axi_rdata;
    logic [1:0] vec_axi_rresp;
    logic [5:0] vec_axi_rid;
    logic vec_axi_rlast, vec_axi_rvalid;
    logic vec_axi_rready;
    logic [39:0] vec_axi_awaddr;
    logic [7:0] vec_axi_awlen;
    logic [2:0] vec_axi_awsize;
    logic [1:0] vec_axi_awburst;
    logic [5:0] vec_axi_awid;
    logic [3:0] vec_axi_awcache;
    logic [2:0] vec_axi_awprot;
    logic vec_axi_awlock;
    logic [3:0] vec_axi_awqos;
    logic vec_axi_awvalid;
    logic vec_axi_awready;
    logic [127:0] vec_axi_wdata;
    logic [15:0] vec_axi_wstrb;
    logic vec_axi_wlast, vec_axi_wvalid;
    logic vec_axi_wready;
    logic [1:0] vec_axi_bresp;
    logic [5:0] vec_axi_bid;
    logic vec_axi_bvalid;
    logic vec_axi_bready;
    logic [1:0] vec_fault=0;
    axi_test_memory vec_mem(.clk(clk), .resetn(resetn), .fault(vec_fault), .araddr(vec_axi_araddr), .arlen(vec_axi_arlen), .arsize(vec_axi_arsize), .arburst(vec_axi_arburst), .arid(vec_axi_arid), .arcache(vec_axi_arcache), .arprot(vec_axi_arprot), .arlock(vec_axi_arlock), .arqos(vec_axi_arqos), .arvalid(vec_axi_arvalid), .arready(vec_axi_arready), .rdata(vec_axi_rdata), .rresp(vec_axi_rresp), .rid(vec_axi_rid), .rlast(vec_axi_rlast), .rvalid(vec_axi_rvalid), .rready(vec_axi_rready), .awaddr(vec_axi_awaddr), .awlen(vec_axi_awlen), .awsize(vec_axi_awsize), .awburst(vec_axi_awburst), .awid(vec_axi_awid), .awcache(vec_axi_awcache), .awprot(vec_axi_awprot), .awlock(vec_axi_awlock), .awqos(vec_axi_awqos), .awvalid(vec_axi_awvalid), .awready(vec_axi_awready), .wdata(vec_axi_wdata), .wstrb(vec_axi_wstrb), .wlast(vec_axi_wlast), .wvalid(vec_axi_wvalid), .wready(vec_axi_wready), .bresp(vec_axi_bresp), .bid(vec_axi_bid), .bvalid(vec_axi_bvalid), .bready(vec_axi_bready));
    logic [39:0] attn_axi_araddr;
    logic [7:0] attn_axi_arlen;
    logic [2:0] attn_axi_arsize;
    logic [1:0] attn_axi_arburst;
    logic [5:0] attn_axi_arid;
    logic [3:0] attn_axi_arcache;
    logic [2:0] attn_axi_arprot;
    logic attn_axi_arlock;
    logic [3:0] attn_axi_arqos;
    logic attn_axi_arvalid;
    logic attn_axi_arready;
    logic [127:0] attn_axi_rdata;
    logic [1:0] attn_axi_rresp;
    logic [5:0] attn_axi_rid;
    logic attn_axi_rlast, attn_axi_rvalid;
    logic attn_axi_rready;
    logic [39:0] attn_axi_awaddr;
    logic [7:0] attn_axi_awlen;
    logic [2:0] attn_axi_awsize;
    logic [1:0] attn_axi_awburst;
    logic [5:0] attn_axi_awid;
    logic [3:0] attn_axi_awcache;
    logic [2:0] attn_axi_awprot;
    logic attn_axi_awlock;
    logic [3:0] attn_axi_awqos;
    logic attn_axi_awvalid;
    logic attn_axi_awready;
    logic [127:0] attn_axi_wdata;
    logic [15:0] attn_axi_wstrb;
    logic attn_axi_wlast, attn_axi_wvalid;
    logic attn_axi_wready;
    logic [1:0] attn_axi_bresp;
    logic [5:0] attn_axi_bid;
    logic attn_axi_bvalid;
    logic attn_axi_bready;
    axi_test_memory attn_mem(.clk(clk), .resetn(resetn), .fault(2'b00), .araddr(attn_axi_araddr), .arlen(attn_axi_arlen), .arsize(attn_axi_arsize), .arburst(attn_axi_arburst), .arid(attn_axi_arid), .arcache(attn_axi_arcache), .arprot(attn_axi_arprot), .arlock(attn_axi_arlock), .arqos(attn_axi_arqos), .arvalid(attn_axi_arvalid), .arready(attn_axi_arready), .rdata(attn_axi_rdata), .rresp(attn_axi_rresp), .rid(attn_axi_rid), .rlast(attn_axi_rlast), .rvalid(attn_axi_rvalid), .rready(attn_axi_rready), .awaddr(attn_axi_awaddr), .awlen(attn_axi_awlen), .awsize(attn_axi_awsize), .awburst(attn_axi_awburst), .awid(attn_axi_awid), .awcache(attn_axi_awcache), .awprot(attn_axi_awprot), .awlock(attn_axi_awlock), .awqos(attn_axi_awqos), .awvalid(attn_axi_awvalid), .awready(attn_axi_awready), .wdata(attn_axi_wdata), .wstrb(attn_axi_wstrb), .wlast(attn_axi_wlast), .wvalid(attn_axi_wvalid), .wready(attn_axi_wready), .bresp(attn_axi_bresp), .bid(attn_axi_bid), .bvalid(attn_axi_bvalid), .bready(attn_axi_bready));
    bitnet_control #(.GROUP_HEADS(GROUP_HEADS)) dut(.*);
    logic [160:0] beats [0:65535];
    logic [32:0] expected [0:1023];
    integer beat_count, packet_count, packets = 0;
    logic [31:0] value;

    task automatic aw(input [15:0] address);
        @(negedge clk);
        s_axi_awaddr = address;
        s_axi_awvalid = 1;
        do @(posedge clk); while (!s_axi_awready);
        @(negedge clk);
        s_axi_awvalid = 0;
    endtask
    task automatic wd(input [31:0] data, input [3:0] strb);
        @(negedge clk);
        s_axi_wdata = data;
        s_axi_wstrb = strb;
        s_axi_wvalid = 1;
        do @(posedge clk); while (!s_axi_wready);
        @(negedge clk);
        s_axi_wvalid = 0;
    endtask
    task automatic write_reg(input [15:0] address, input [31:0] data,
                             input [3:0] strb = 15, input integer order = 0,
                             input [1:0] response = 0);
        if (order == 0) begin aw(address); wd(data, strb); end
        else if (order == 1) begin wd(data, strb); aw(address); end
        else fork aw(address); wd(data, strb); join
        wait(s_axi_bvalid);
        repeat (3) begin
            @(negedge clk);
            if (!s_axi_bvalid || s_axi_bresp !== response || s_axi_awready || s_axi_wready)
                $fatal(1, "Write response/backpressure mismatch at %h", address);
        end
        s_axi_bready = 1;
        @(negedge clk);
        s_axi_bready = 0;
    endtask
    task automatic read_reg(input [15:0] address, output [31:0] data,
                            input [1:0] response = 0);
        @(negedge clk);
        s_axi_araddr = address;
        s_axi_arvalid = 1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk);
        s_axi_arvalid = 0;
        wait(s_axi_rvalid);
        data = s_axi_rdata;
        if(address==16'h080c && response==0 && !dut.gc_output_valid) $fatal(1,"Generation output popped before R response");
        repeat (3) begin
            @(negedge clk);
            if (!s_axi_rvalid || s_axi_rresp !== response || s_axi_rdata !== data)
                $fatal(1, "Read response unstable/wrong at %h", address);
            if (address == 16'h005c && response == 0 && !dut.dot_out_valid)
                $fatal(1, "Result popped before R channel acceptance");
        end
        s_axi_rready = 1;
        @(negedge clk);
        s_axi_rready = 0;
    endtask


    task automatic ddr_setup(input [39:0] address, input [31:0] length, input [31:0] seed);
        write_reg('h108,address[31:0]);
        write_reg('h10c,{24'd0,address[39:32]});
        write_reg('h110,length);
        write_reg('h114,seed);
    endtask
    task automatic ddr_wait(input [2:0] errors, input [31:0] beat_count);
        logic [31:0] status;
        do read_reg('h104,status); while (!status[1]);
        if (status !== {27'd0,errors,2'b10} || !irq) $fatal(1,"DDR status/IRQ wrong: %h expected errors %h IRQ %b address %h",status,errors,irq,dut.ddr_addr);
        if (mem.rc || mem.wc || mem.bc) $fatal(1,"DDR completed before traffic drained");
        read_reg('h11c,status);
        if (status !== beat_count) $fatal(1,"DDR beat count wrong");
        if ($test$plusargs("DDR_ONLY"))
            $display("DDR_CADENCE op=%0d beats=%0d cycles=%0d",dut.ddr.operation,beat_count,dut.ddr_cycles);
        repeat(3) @(negedge clk);
        if (!irq) $fatal(1,"DDR IRQ not sticky");
        write_reg('h130,1,0);
        if (!irq) $fatal(1,"Zero-strobe cleared DDR IRQ");
        write_reg('h130,1);
        if (irq) $fatal(1,"DDR IRQ not cleared");
    endtask
    task automatic ddr_tests;
        logic [39:0] addr;
        logic [31:0] seed, expected_checksum, word_value, got;
        integer before_ar, before_aw;
        addr=40'h800000ff0; seed=32'hffffffe0;
        write_reg('h14,4);
        ddr_setup(addr,8192,seed);
        mem.memory[((addr-16)>>4)&32767]='1;
        mem.memory[((addr+8192)>>4)&32767]='1;
        write_reg('h100,2);
        // Arguments can be prepared for the next request without changing the active transfer.
        write_reg('h114,0);
        write_reg('h100,1,15,0,2); // busy submission must return SLVERR
        ddr_wait(0,512);
        expected_checksum=0;
        for (int i=0;i<2048;i++) begin
            word_value=seed+i;
            if (mem.memory[((addr+i*4)>>4)&32767][(i%4)*32 +:32] !== word_value)
                $fatal(1,"DDR pattern mismatch at word %0d",i);
            expected_checksum ^= word_value;
        end
        if (mem.memory[((addr-16)>>4)&32767] !== '1 || mem.memory[((addr+8192)>>4)&32767] !== '1)
            $fatal(1,"DDR write damaged canary");
        ddr_setup(addr,8192,seed);
        write_reg('h100,1); ddr_wait(0,512);
        read_reg('h134,got);
        if (got !== expected_checksum) $fatal(1,"DDR checksum wrong");
        mem.memory[((addr+32)>>4)&32767][0] ^= 1'b1;
        write_reg('h100,1); ddr_wait(4,512);
        read_reg('h12c,got);
        if (got !== 1) $fatal(1,"DDR mismatch count wrong");
        write_reg('h100,3); ddr_wait(0,512);
        read_reg('h134,got);
        if (got !== (expected_checksum^1)) $fatal(1,"DDR arbitrary read checksum wrong");
        memory_fault=1;
        write_reg('h100,3); ddr_wait(2,512);
        memory_fault=2;
        write_reg('h100,2); ddr_wait(2,512);
        memory_fault=0;
        // Legal final beat of the reserved region.
        ddr_setup(40'h87ffffff0,16,seed);
        write_reg('h100,2); ddr_wait(0,1);
        write_reg('h100,1); ddr_wait(0,1);
        // Two consecutive beats cross the 32-bit pattern wrap. A mismatch in
        // the final beat must still be counted before command completion.
        ddr_setup(addr,32,32'hfffffffe);
        write_reg('h100,2); ddr_wait(0,2);
        for (int i=0;i<8;i++)
            if (mem.memory[((addr+i*4)>>4)&32767][(i%4)*32 +:32] !== (32'hfffffffe+32'(i)))
                $fatal(1,"DDR wrap pattern mismatch at word %0d",i);
        mem.memory[((addr+16)>>4)&32767][0] ^= 1'b1;
        write_reg('h100,1); ddr_wait(4,2);
        read_reg('h12c,got);
        if (got !== 1) $fatal(1,"DDR final-beat mismatch count wrong");
        before_ar=mem.accepted_ar; before_aw=mem.accepted_aw;
        for (int i=0;i<6;i++) begin
            case(i)
                0: ddr_setup(40'h7fffffff0,16,0);
                1: ddr_setup(40'h880000000,16,0);
                2: ddr_setup(40'h87ffffff0,32,0);
                3: ddr_setup(addr,0,0);
                4: ddr_setup(addr+1,16,0);
                5: ddr_setup(addr,17,0);
            endcase
            write_reg('h100,2); ddr_wait(1,0);
        end
        ddr_setup(addr,16,0);
        write_reg('h100,0); ddr_wait(1,0);
        if (mem.accepted_ar != before_ar || mem.accepted_aw != before_aw)
            $fatal(1,"Invalid DDR request generated traffic");
        resetn=0;
        repeat(3) @(negedge clk);
        resetn=1;
        read_reg('h104,got);
        if (got !== 0 || irq) $fatal(1,"DDR diagnostic reset failed");
        write_reg('h14,4);
        ddr_setup(addr,16,32'hffffffff);
        write_reg('h100,2); ddr_wait(0,1);
        if (mem.memory[(addr>>4)&32767] !== {32'd2,32'd1,32'd0,32'hffffffff})
            $fatal(1,"DDR pattern failed after reset");
        write_reg('h14,3);
    endtask


    task automatic mvm_tests;
        logic [31:0] status;
        localparam integer RADIX3=bitnet_model_pkg::MODEL_ABI==2;
        localparam integer ROW_BEATS=RADIX3 ? 32 : 40;
        integer sum,code;
        logic [127:0] result_beat;
        logic [15:0] bf16_expected[0:4]='{16'h3f30,16'hbfa8,16'h3f20,16'h3f30,16'hbfa8};
        logic [15:0] quant_expected[0:4]='{16'hbf00,16'h0000,16'h3f00,16'hbf00,16'h0000};
        read_reg('h24,status);
        if(status!=bitnet_model_pkg::MODEL_ABI) $fatal(1,"Firmware model ABI register mismatch");
        write_reg('h24,0,15,0,2);
        for (int mode=0;mode<8;mode++) begin
        write_reg('h14,8);
        // 5 rows x 2560 columns, testing both cache replay and partial output beat.
        for (int i=0;i<2560;i++) begin
            if (mode&4) mvm_mem.memory[i/8][(i%8)*16 +: 16]=16'h3f80;
            else if (mode&1) mvm_mem.memory[i/8][(i%8)*16 +: 16]=((i%64)-32)*1024;
            else mvm_mem.memory[i/16][(i%16)*8 +: 8]=(i%64)-32;
        end
        for(integer i=0;i<320;i++) mem.memory[i]=mvm_mem.memory[i];
        write_reg('h240,32'h3f000000);
        write_reg('h240,(mode&1) ? 32'hfffffff3 : 32'hfffffffd,3);
        read_reg('h240,status);
        if (status!==((mode&1) ? 32'h3f0001f3 : 32'h3f0001fd)) $fatal(1,"Scaling register/strobes wrong");
        write_reg('h23c,mode);
        write_reg('h23c,!mode,14); // byte zero disabled
        read_reg('h23c,status);
        if (status!==32'(mode)) $fatal(1,"MVM mode strobe/readback wrong");
        for (int row=0;row<5;row++) begin
            for(integer i=0;i<ROW_BEATS;i++) mvm_mem.memory[4096+row*ROW_BEATS+i]=0;
            for (int col=0;col<2560;col++) begin
                if(RADIX3)
                    mvm_mem.memory[4096+row*ROW_BEATS+col/80][((col/5)%16)*8+:8]+=(col+row)%3*(3**(col%5));
                else mvm_mem.memory[4096+row*ROW_BEATS+col/64][(col%64)*2 +: 2]=(col+row)%3;
            end
            for(integer i=0;i<ROW_BEATS;i++) mem.memory[4096+row*ROW_BEATS+i]=mvm_mem.memory[4096+row*ROW_BEATS+i];
        end
        for(integer i=8191;i<=8194;i++) begin mvm_mem.memory[i]='1;mem.memory[i]='1;end
        write_reg('h208,0); write_reg('h20c,8);
        write_reg('h210,'h10000); write_reg('h214,8);
        write_reg('h218,'h20000); write_reg('h21c,8);
        write_reg('h220,{16'd5,16'd2560});
        write_reg('h200,1);
        write_reg('h100,1,15,0,2); // HP0 belongs to matvec until both children drain.
        if(dut.ddr_busy) $fatal(1,"Diagnostic stole matvec port");
        write_reg('h23c,!mode); // active descriptor is already latched
        write_reg('h240,0);
        write_reg('h200,1,15,0,2); // rejected while the existing operation owns its arguments
        do read_reg('h204,status); while (!status[1]);
        if (status!==2 || !irq) $fatal(1,"MVM completion/IRQ wrong");
        for (int row=0;row<5;row++) begin
            sum=0;
            for (int col=0;col<2560;col++) begin
                code=(col+row)%3;
                sum+=((mode&4) ? 16384 : ((col%64)-32)*((mode&1) ? 1024 : 1))*(code-1);
            end
            if (mode&2) begin
                if (mvm_mem.memory[8192][row*16 +:16]!==((mode&4) ? quant_expected[row] : bf16_expected[row])) $fatal(1,"MVM BF16 register result mismatch");
            end else begin
                result_beat=row<4 ? mvm_mem.memory[8192+row/4] : mem.memory[8192+row/4];
                if(result_beat[(row%4)*32+:32]!==32'(sum)) $fatal(1,"MVM register-path result mismatch");
            end
        end
        if (((mode&2) ? mvm_mem.memory[8192][127:80]!==0 : mem.memory[8193][127:32]!==0) ||
            mvm_mem.memory[8191]!=='1 || mvm_mem.memory[8194]!=='1 || mem.memory[8191]!=='1 || mem.memory[8194]!=='1)
            $fatal(1,"MVM padding/canary mismatch");
        if(mem.memory[8192]!=='1 || (!(mode&2) && mvm_mem.memory[8193]!=='1)) $fatal(1,"MVM crossed output partition");
        read_reg('h228,status);
        if (status!==32'(5*ROW_BEATS+((mode&2) ? 1 : 2)*(160+((mode&5)!=0)*160))) $fatal(1,"MVM read beat count");
        read_reg('h22c,status);
        if (status!==32'((mode&2) ? 1 : 2)) $fatal(1,"MVM write beat count");
        write_reg('h238,1,0);
        if (!irq) $fatal(1,"MVM zero-strobe ack changed IRQ");
        write_reg('h238,1);
        if (irq) $fatal(1,"MVM ack failed");
        write_reg('h220,0);
        write_reg('h200,1);
        read_reg('h204,status);
        if (status!==6 || !irq) $fatal(1,"MVM invalid dimensions not reported");
        write_reg('h238,1); write_reg('h14,3);
        end
    endtask

    task automatic vec_setup(input [39:0] a, input [39:0] b, input [39:0] y,
                             input [31:0] length, input [31:0] eps);
        write_reg('h308,a[31:0]);   write_reg('h30c,{24'd0,a[39:32]});
        write_reg('h310,b[31:0]);   write_reg('h314,{24'd0,b[39:32]});
        write_reg('h318,y[31:0]);   write_reg('h31c,{24'd0,y[39:32]});
        write_reg('h320,length);    write_reg('h324,eps);
    endtask
    task automatic vec_tests;
        // A residual addition through the third AXI master, checked against a
        // sum computed here in the same double-rounded BF16 arithmetic.
        localparam logic [39:0] VA=40'h800002000, VB=40'h800003000, VY=40'h800004000;
        localparam integer LENGTH=128;
        logic [31:0] status, got, sum;
        logic [15:0] left, right;
        write_reg('h14,16);
        for (int i=0;i<LENGTH/8;i++) begin
            for (int lane=0;lane<8;lane++) begin
                vec_mem.memory[((VA+i*16)>>4)&32767][lane*16 +:16]=16'h3f80+8*i+lane;
                vec_mem.memory[((VB+i*16)>>4)&32767][lane*16 +:16]=16'hbf00+i-lane;
            end
        end
        vec_mem.memory[((VY-16)>>4)&32767]='1;
        vec_mem.memory[((VY+(LENGTH/8)*16)>>4)&32767]='1;
        vec_setup(VA,VB,VY,LENGTH,32'h3727c5ac);
        write_reg('h300,{28'd0,3'd1,1'b1});
        // A busy submission must be refused without disturbing the transfer.
        write_reg('h300,{28'd0,3'd1,1'b1},15,0,2);
        do read_reg('h304,status); while (!status[1]);
        if (status!==2 || !irq) $fatal(1,"Vector completion/IRQ wrong: %h",status);
        if (vec_mem.rc || vec_mem.wc || vec_mem.bc)
            $fatal(1,"Vector completed before traffic drained");
        read_reg('h32c,got); if (got!==2*LENGTH/8) $fatal(1,"Vector read beats wrong: %0d",got);
        read_reg('h330,got); if (got!==LENGTH/8) $fatal(1,"Vector write beats wrong: %0d",got);
        for (int i=0;i<LENGTH/8;i++)
            for (int lane=0;lane<8;lane++) begin
                left=vec_mem.memory[((VA+i*16)>>4)&32767][lane*16 +:16];
                right=vec_mem.memory[((VB+i*16)>>4)&32767][lane*16 +:16];
                // FP32 sum, then round to nearest even, matching the contract.
                sum=$shortrealtobits($bitstoshortreal({left,16'd0})+
                                     $bitstoshortreal({right,16'd0}));
                sum=sum+32'h7fff+{31'd0,sum[16]};
                if (vec_mem.memory[((VY+i*16)>>4)&32767][lane*16 +:16]!==sum[31:16])
                    $fatal(1,"Vector result mismatch at %0d",i*8+lane);
            end
        if (vec_mem.memory[((VY-16)>>4)&32767]!=='1 ||
            vec_mem.memory[((VY+(LENGTH/8)*16)>>4)&32767]!=='1)
            $fatal(1,"Vector write damaged canary");
        write_reg('h338,1,0);
        if (!irq) $fatal(1,"Zero-strobe ack changed vector IRQ");
        write_reg('h338,1);
        if (irq) $fatal(1,"Vector ack failed");
        // RoPE uses the same HP path and IRQ, with a latched position register.
        read_reg('h8,got); if (!(got&32'h100)) $fatal(1,"RoPE capability missing");
        for (int i=0;i<16;i++) vec_mem.memory[((VA+i*16)>>4)&32767]=0;
        vec_mem.memory[(VA>>4)&32767][15:0]=16'h3f80;
        vec_setup(VA,VB,VY,128,0);
        write_reg('h340,32'hffff0001);
        read_reg('h340,got); if (got!=1) $fatal(1,"RoPE position readback wrong");
        write_reg('h340,4096,0);
        read_reg('h340,got); if (got!=1) $fatal(1,"Zero-strobe position write changed value");
        write_reg('h300,11);
        write_reg('h340,4096); // Must affect only the next command.
        do read_reg('h304,status); while (!status[1]);
        if (status!=2 || !irq) $fatal(1,"RoPE status/IRQ wrong");
        for (int i=0;i<16;i++) begin
            if (vec_mem.memory[((VY+i*16)>>4)&32767]!==
                (i==0 ? 128'h3f0a : i==8 ? 128'h3f57 : 128'd0))
                $fatal(1,"Position-one RoPE result wrong at beat %0d",i);
        end
        read_reg('h32c,got); if (got!=16) $fatal(1,"RoPE read counter wrong");
        read_reg('h330,got); if (got!=16) $fatal(1,"RoPE write counter wrong");
        write_reg('h338,1);
        write_reg('h300,11);
        do read_reg('h304,status); while (!status[1]);
        if (status!=6) $fatal(1,"Out-of-context RoPE position not rejected");
        write_reg('h338,1);
        // A rejected descriptor completes immediately and generates no traffic.
        vec_setup(VA,VB,VY,LENGTH+4,32'h3727c5ac);
        write_reg('h300,{28'd0,3'd1,1'b1});
        do read_reg('h304,status); while (!status[1]);
        if (status!=={23'd0,7'b0000001,2'b10}) $fatal(1,"Vector rejection not reported: %h",status);
        write_reg('h338,1); write_reg('h14,3);
    endtask

    task automatic decoder_tests;
        logic [31:0] got;
        integer polls;
        write_reg('h14,128); read_reg('h14,got);
        if(got!=128) $fatal(1,"Decoder IRQ enable missing");
        write_reg('h608,32'h11223344); write_reg('h608,32'haabbccdd,5);
        read_reg('h608,got); if(got!=32'h11bb33dd) $fatal(1,"Decoder token strobes");
        write_reg('h60c,32'hffff0000); read_reg('h60c,got);
        if(got!=0) $fatal(1,"Decoder position mask");
        write_reg('h600,1,0); read_reg('h604,got);
        if(got!=0) $fatal(1,"Zero-strobe decoder start");
        write_reg('h608,128256); write_reg('h600,1); read_reg('h604,got);
        if(got!=10 || !irq) $fatal(1,"Decoder invalid token/status IRQ");
        write_reg('h628,1,0); if(!irq) $fatal(1,"Zero-strobe decoder ACK");
        write_reg('h628,1); if(irq) $fatal(1,"Decoder ACK failed");
        write_reg('h600,3); polls=0;
        do begin read_reg('h604,got); polls++; end while(!got[1] && polls<100);
        if(got!=2) $fatal(1,"Decoder clear failed");
        read_reg('h620,got); if(got!=32'(bitnet_board_pkg::SCRATCH_BASE+'h44000)) $fatal(1,"Decoder result low address");
        read_reg('h624,got); if(got!=8) $fatal(1,"Decoder result high address");
        write_reg('h628,1);
        for(integer i=0;i<320;i++) vec_mem.memory[(('h1000+i*16)>>4)&32767]={8{16'h3f80}};
        vec_fault=1; write_reg('h608,0); write_reg('h60c,0); write_reg('h600,1);
        // Embedding reads are still draining while conflicting clients execute.
        write_reg('h500,3,15,0,2); write_reg('h300,1,15,0,2);
        write_reg('h100,0,15,0,2); write_reg('h200,1,15,0,2);
        write_reg('h400,1,15,0,2); write_reg('h338,1,15,0,2);
        write_reg('h238,1,15,0,2); write_reg('h440,1,15,0,2);
        write_reg('h130,1,15,0,2); write_reg('h600,3,15,0,2);
        write_reg('h700,1,15,0,2); write_reg('h73c,1);
        write_reg('h800,1,15,0,2); write_reg('h808,1,15,0,2);
        write_reg('h628,1); write_reg('h538,1);
        write_reg('h608,123); write_reg('h60c,17);
        polls=0;
        do begin read_reg('h604,got); polls++; end while(!got[1] && polls<1000);
        if(got!=38 || !irq) $fatal(1,"Decoder embedding fault/status e=%h",got);
        read_reg('h618,got); if(got!=0) $fatal(1,"Failed embedding advanced prefix");
        read_reg('h61c,got); if(got!=2) $fatal(1,"Decoder lost embedding detail");
        read_reg('h18,got); if(got!=128) $fatal(1,"Intermediate decoder IRQ leaked %h",got);
        if(vec_mem.rc || vec_mem.wc || vec_mem.bc) $fatal(1,"Decoder ended before DMA drain");
        vec_fault=0; write_reg('h628,1); write_reg('h600,1); read_reg('h604,got);
        if(got!=262) $fatal(1,"Faulted decoder did not require clear");
        write_reg('h600,3); polls=0;
        do begin read_reg('h604,got); polls++; end while(!got[1] && polls<100);
        if(got!=2) $fatal(1,"Decoder fault recovery clear failed");
        write_reg('h628,1); write_reg('h14,2);
    endtask

    // Public generation control test uses child stubs only for long successful
    // sequences. Existing tests below retain real decoder/head DMA coverage.
    logic gc_stub=0,stub_ddone=0,stub_hdone=0;
    logic [12:0] stub_prefix=0;
    logic [31:0] stub_token=0;
    integer stub_delay=0,stub_hdelay=0,stub_heads=0;
    logic stub_clear=0;
    always @(posedge clk) if(gc_stub) begin
        if(dut.gc_dec_ack) stub_ddone<=0;
        if(dut.gc_head_ack) stub_hdone<=0;
        if(dut.gc_dec_cmd) begin
            if(stub_delay || stub_hdelay || !dut.gc_owned) $fatal(1,"Generation decoder ownership");
            if(!dut.gc_dec_clear && (dut.layer.cmd_position!=stub_prefix ||
                dut.layer.cmd_token!=(stub_prefix==0 ? 10 : stub_prefix==1 ? 11 : stub_prefix==20 ? 77 : stub_prefix+98)))
                $fatal(1,"Public generation decoder descriptor pos=%0d token=%0d",stub_prefix,dut.layer.cmd_token);
            stub_delay<=6;stub_clear<=dut.gc_dec_clear;
        end
        if(stub_delay>0) begin
            stub_delay<=stub_delay-1;
            if(stub_delay==1) begin stub_ddone<=1;stub_prefix<=stub_clear ? 0 : stub_prefix+1'b1;end
        end
        if(dut.gc_head_cmd) begin
            if(stub_delay || stub_hdelay || !dut.gc_owned || dut.head_dma.cmd_capture ||
               dut.head_dma.cmd_first_row!=0 || dut.head_dma.cmd_rows!=128256 ||
               dut.head_dma.cmd_hidden_addr!=40'(bitnet_board_pkg::SCRATCH_BASE+'h44000)) $fatal(1,"Public generation head descriptor");
            stub_hdelay<=7;
        end
        if(stub_hdelay>0) begin
            stub_hdelay<=stub_hdelay-1;
            if(stub_hdelay==1) begin stub_hdone<=1;stub_token<=100+stub_heads;stub_heads<=stub_heads+1;end
        end
    end
    task automatic generation_tests;
        logic [31:0] got;
        integer polls;
        write_reg('h14,512);read_reg('h14,got);if(got!=512) $fatal(1,"Generation IRQ enable");
        write_reg('h14,5,1);read_reg('h14,got);if(got!=517) $fatal(1,"IRQ low byte clobbered generation bit");
        write_reg('h14,512);read_reg('h80c,got,2);
        write_reg('h800,1,0);read_reg('h804,got);if(got!=0) $fatal(1,"Generation zero strobe");
        write_reg('h800,1);read_reg('h804,got);if(got!=18 || !irq) $fatal(1,"Empty generation descriptor");
        write_reg('h82c,1);if(irq) $fatal(1,"Generation ACK");
        write_reg('h808,10,1,0,2);write_reg('h808,128256,15,0,2);
        read_reg('h814,got);if(got) $fatal(1,"Invalid append changed state");
        // Real decoder clear and embedding read error propagate through parent.
        write_reg('h800,3);polls=0;
        do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=2) $fatal(1,"Real generation clear");
        write_reg('h808,0);vec_fault=1;write_reg('h800,1);
        write_reg('h600,1,15,0,2);write_reg('h700,1,15,0,2);write_reg('h500,3,15,0,2);
        polls=0;do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=294) $fatal(1,"Real decoder fault did not reach generation %h",got);
        read_reg('h18,got);if(got!=512) $fatal(1,"Child IRQ leaked to generation");
        vec_fault=0;write_reg('h800,3);polls=0;
        do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=2) $fatal(1,"Generation fault clear");
        // Stub private children, preserving all public host control/mux logic.
        force dut.layer.cmd_valid=0;force dut.head_dma.cmd_valid=0;
        force dut.dc_ready=1;force dut.hc_ready=1;
        force dut.dc_done=stub_ddone;force dut.dc_valid_tokens=stub_prefix;
        force dut.dc_errors=0;force dut.dc_faulted=0;
        force dut.hc_done=stub_hdone;force dut.hc_token=stub_token;force dut.hc_errors=0;
        gc_stub=1;
        write_reg('h808,10);write_reg('h808,11);
        write_reg('h100,0,15,0,2);write_reg('h200,1,15,0,2);
        write_reg('h300,1,15,0,2);write_reg('h400,1,15,0,2);
        write_reg('h500,3,15,0,2);write_reg('h600,3,15,0,2);write_reg('h700,1,15,0,2);
        write_reg('h810,18);write_reg('h800,1);
        wait(stub_heads==16);repeat(100) @(negedge clk);
        if(!dut.gc_busy || stub_heads!=16 || dut.gc_process!=18 || dut.gc_append!=18) $fatal(1,"Public output FIFO stall");
        write_reg('h800,3,15,0,2);write_reg('h808,99,15,0,2);
        write_reg('h130,1,15,0,2);write_reg('h238,1,15,0,2);write_reg('h338,1,15,0,2);write_reg('h440,1,15,0,2);
        write_reg('h628,1);write_reg('h73c,1);write_reg('h538,1);write_reg('h82c,1);
        write_reg('h810,1);write_reg('h608,999);write_reg('h708,0);write_reg('h71c,1);
        read_reg('h18,got);if(got!=512) $fatal(1,"Generation-only IRQ while FIFO stalled");
        for(integer i=0;i<18;i++) begin
            polls=0;do begin read_reg('h804,got);polls++;end while(!got[3] && polls<1000);
            read_reg('h80c,got);if(got!=100+i) $fatal(1,"Public output token order");
        end
        polls=0;do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=258 || dut.gc_generated!=18 || dut.gc_process!=19 || dut.gc_append!=20) $fatal(1,"Public generation final cursors %h",got);
        read_reg('h80c,got,2);write_reg('h82c,1);if(irq) $fatal(1,"Terminal generation IRQ ACK");
        write_reg('h808,77);write_reg('h800,1);
        polls=0;do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=266 || dut.gc_process!=21 || dut.gc_append!=22) $fatal(1,"Second prompt progression");
        // Hold the final output response and attempt clear; no FIFO pop until R handshake.
        @(negedge clk);s_axi_araddr='h80c;s_axi_arvalid=1;
        do @(posedge clk);while(!s_axi_arready);
        @(negedge clk);s_axi_arvalid=0;wait(s_axi_rvalid);
        if(s_axi_rdata!=118 || !dut.gc_output_valid) $fatal(1,"Held output response");
        write_reg('h800,3,15,0,2);
        if(!dut.gc_output_valid || s_axi_rdata!=118) $fatal(1,"Clear/pop during stalled R");
        s_axi_rready=1;@(negedge clk);s_axi_rready=0;
        write_reg('h800,3);polls=0;
        do begin read_reg('h804,got);polls++;end while(!got[1] && polls<1000);
        if(got!=2 || dut.gc_append || dut.gc_output_valid) $fatal(1,"Public generation context clear");
        gc_stub=0;
        release dut.layer.cmd_valid;release dut.head_dma.cmd_valid;
        release dut.dc_ready;release dut.hc_ready;release dut.dc_done;release dut.dc_valid_tokens;
        release dut.dc_errors;release dut.dc_faulted;release dut.hc_done;release dut.hc_token;release dut.hc_errors;
        @(negedge clk);resetn=0;repeat(5) @(negedge clk);resetn=1;repeat(3) @(negedge clk);
        write_reg('h14,2);
    endtask

    task automatic head_tests;
        localparam logic [39:0] X=40'(bitnet_board_pkg::SCRATCH_BASE+'h40000),Y=40'(bitnet_board_pkg::SCRATCH_BASE+'h50000),W=40'h800001000;
        logic [31:0] got;
        integer polls,mv_ar,ve_ar,at_ar;
        write_reg('h14,0);
        write_reg('h14,256,1); read_reg('h14,got); if(got!=0) $fatal(1,"Head IRQ wrong byte enabled");
        write_reg('h14,256,2); write_reg('h14,1,1); read_reg('h14,got);
        if(got!=257) $fatal(1,"Head IRQ byte write clobbered another byte");
        write_reg('h14,0,1); read_reg('h14,got); if(got!=256) $fatal(1,"Head IRQ upper bit lost");
        write_reg('h708,32'h11223344); write_reg('h708,32'haabbccdd,5);
        read_reg('h708,got); if(got!=32'h11bb33dd) $fatal(1,"Head address strobes");
        write_reg('h70c,32'hffffff08); read_reg('h70c,got); if(got!=8) $fatal(1,"Head high address mask");
        write_reg('h718,32'h12345678); write_reg('h718,0,0);
        read_reg('h718,got); if(got!=32'h12345678) $fatal(1,"Head zero strobes");
        write_reg('h71c,0);
        write_reg('h700,1,0); read_reg('h704,got); if(got!=0) $fatal(1,"Zero-strobe head start");
        write_reg('h700,1); read_reg('h704,got); if(got!=6 || !irq) $fatal(1,"Invalid head descriptor");
        write_reg('h73c,1,2); if(!irq) $fatal(1,"Wrong-byte head ACK");
        write_reg('h73c,1); if(irq) $fatal(1,"Head ACK failed");
        for(integer i=0;i<320;i++) mem.memory[((X+i*16)>>4)&32767]={8{16'h3f80}};
        for(integer row=0;row<3;row++)
            for(integer i=0;i<320;i++) mem.memory[((W+row*5120+i*16)>>4)&32767]=row==0 ? {8{16'hbf80}} : {8{16'h4000}};
        mem.memory[((Y-16)>>4)&32767]='1; mem.memory[((Y+16)>>4)&32767]='1;
        for(integer fault_case=0;fault_case<3;fault_case++) begin
            memory_fault=fault_case==1 ? 2'd1 : 2'd0;
            write_reg('h708,X[31:0]); write_reg('h70c,X[39:32]);
            write_reg('h710,Y[31:0]); write_reg('h714,Y[39:32]);
            write_reg('h718,0); write_reg('h71c,3);
            mv_ar=mvm_mem.accepted_ar; ve_ar=vec_mem.accepted_ar; at_ar=attn_mem.accepted_ar;
            write_reg('h700,3); read_reg('h704,got); if(!got[0]) $fatal(1,"Head did not start");
            write_reg('h100,1,15,0,2); write_reg('h200,1,15,0,2);
            write_reg('h300,1,15,0,2); write_reg('h400,1,15,0,2);
            write_reg('h500,1,15,0,2); write_reg('h600,1,15,0,2); write_reg('h700,1,15,0,2);
            write_reg('h800,1,15,0,2); write_reg('h808,1,15,0,2);
            write_reg('h130,1,15,0,2); write_reg('h238,1,15,0,2);
            write_reg('h338,1,15,0,2); write_reg('h440,1,15,0,2);
            write_reg('h538,1); write_reg('h628,1); write_reg('h73c,1);
            write_reg('h708,0); write_reg('h718,128256); write_reg('h71c,0);
            if(!dut.hc_busy || dut.ddr_busy || dut.lc_busy || dut.mvm_busy || dut.vec_busy || dut.attn_busy)
                $fatal(1,"Head ownership lost to competing command or ACK");
            polls=0;
            do begin read_reg('h704,got); polls++; end while(!got[1] && polls<2000);
            if(got!==(fault_case==1 ? 32'd10 : 32'd2) || !irq) $fatal(1,"Head completion %h",got);
            read_reg('h18,got); if(got!=256) $fatal(1,"Head child/stale IRQ leaked %h",got);
            read_reg('h724,got); if(got!==(fault_case==1 ? 32'hffffffff : 32'd1)) $fatal(1,"Head token");
            read_reg('h728,got); if(got!==(fault_case==1 ? 32'd0 : 32'h45a0)) $fatal(1,"Head winning logit");
            read_reg('h72c,got); if(got!=1280) $fatal(1,"Head read count");
            read_reg('h730,got); if(got!=1) $fatal(1,"Head write count");
            read_reg('h734,got); if(got!=3) $fatal(1,"Head row count");
            if(mem.memory[(Y>>4)&32767]!=={80'd0,16'h45a0,16'h45a0,16'hc520}) $fatal(1,"Head captured logits");
            if(mem.memory[((Y-16)>>4)&32767]!=='1 || mem.memory[((Y+16)>>4)&32767]!=='1) $fatal(1,"Head canaries");
            if(mem.rc || mem.wc || mem.bc || mvm_mem.accepted_ar!=mv_ar || vec_mem.accepted_ar!=ve_ar || attn_mem.accepted_ar!=at_ar)
                $fatal(1,"Head completion/AXI isolation");
            write_reg('h73c,1); if(irq) $fatal(1,"Head IRQ did not clear");
        end
        memory_fault=0;
        // Exercise all three public head ports, including fault isolation and ties.
        for(integer i=0;i<320;i++) begin
            mem.memory[((X+i*16)>>4)&32767]={8{16'h3f80}};
            mvm_mem.memory[((X+i*16)>>4)&32767]={8{16'h3f80}};
            vec_mem.memory[((X+i*16)>>4)&32767]={8{16'h3f80}};
        end
        for(integer row=0;row<19;row++) for(integer i=0;i<320;i++) begin
            mem.memory[((W+row*5120+i*16)>>4)&32767]=row==0 ? {8{16'hbf80}} : {8{16'h4000}};
            mvm_mem.memory[((W+row*5120+i*16)>>4)&32767]=row==0 ? {8{16'hbf80}} : {8{16'h4000}};
            vec_mem.memory[((W+row*5120+i*16)>>4)&32767]=row==0 ? {8{16'hbf80}} : {8{16'h4000}};
        end
        for(integer fault_case=0;fault_case<7;fault_case++) begin
            memory_fault=fault_case==1 ? 2'd1 : 2'd0;
            mvm_memory_fault=fault_case==2 ? 2'd1 : fault_case==3 ? 2'd2 : 2'd0;
            vec_fault=fault_case==5 ? 2'd1 : fault_case==6 ? 2'd2 : 2'd0;
            for(integer i=0;i<320;i++) vec_mem.memory[((W+17*5120+i*16)>>4)&32767]=
                fault_case==4 ? {8{16'h4000}} : {8{16'h4080}};
            for(integer i=-1;i<4;i++) begin
                mem.memory[((Y+i*16)>>4)&32767]='1;
                mvm_mem.memory[((Y+i*16)>>4)&32767]='1;
                vec_mem.memory[((Y+i*16)>>4)&32767]='1;
            end
            write_reg('h708,X[31:0]); write_reg('h70c,X[39:32]);
            write_reg('h710,Y[31:0]); write_reg('h714,Y[39:32]);
            write_reg('h718,0); write_reg('h71c,19);
            mv_ar=mvm_mem.accepted_ar; ve_ar=vec_mem.accepted_ar; at_ar=attn_mem.accepted_ar;
            write_reg('h700,3);
            write_reg('h100,1,15,0,2); write_reg('h200,1,15,0,2);
            write_reg('h238,1,15,0,2); write_reg('h300,1,15,0,2); write_reg('h338,1,15,0,2); write_reg('h800,1,15,0,2);
            write_reg('h73c,1);
            if(!dut.hc_busy || dut.mvm_busy || dut.ddr_busy || dut.vec_busy) $fatal(1,"Three-port head ownership lost");
            polls=0;
            do begin read_reg('h704,got); polls++; end while(!got[1] && polls<10000);
            if(got!==(fault_case==1 || fault_case==2 || fault_case==5 ? 32'd10 : fault_case==3 || fault_case==6 ? 32'd18 : 32'd2) || !irq)
                $fatal(1,"Three-port head completion %h",got);
            read_reg('h18,got); if(got!=256) $fatal(1,"Three-port head child IRQ leaked");
            read_reg('h724,got);
            if(got!==(fault_case!=0 && fault_case!=4 ? 32'hffffffff : fault_case==4 ? 32'd1 : 32'd17))
                $fatal(1,"Three-port head selection");
            read_reg('h728,got);
            if(got!==(fault_case!=0 && fault_case!=4 ? 32'd0 : fault_case==4 ? 32'h45a0 : 32'h4620))
                $fatal(1,"Three-port head winning value");
            read_reg('h72c,got); if(got!=7040) $fatal(1,"Three-port head read count");
            read_reg('h730,got); if(got!=3) $fatal(1,"Three-port head write count");
            read_reg('h734,got); if(got!=19) $fatal(1,"Three-port head row count");
            if(mem.memory[(Y>>4)&32767]!=={{7{16'h45a0}},16'hc520} ||
               mvm_mem.memory[((Y+16)>>4)&32767]!=={8{16'h45a0}} ||
               vec_mem.memory[((Y+32)>>4)&32767]!=={80'd0,16'h45a0,(fault_case==4 ? 16'h45a0 : 16'h4620),16'h45a0})
                $fatal(1,"Three-port head captured logits");
            if(mem.memory[((Y+16)>>4)&32767]!=='1 || mem.memory[((Y+32)>>4)&32767]!=='1 ||
               mvm_mem.memory[(Y>>4)&32767]!=='1 || mvm_mem.memory[((Y+32)>>4)&32767]!=='1 ||
               vec_mem.memory[(Y>>4)&32767]!=='1 || vec_mem.memory[((Y+16)>>4)&32767]!=='1)
                $fatal(1,"Crossed partition write");
            if(mem.rc || mem.wc || mem.bc || mvm_mem.rc || mvm_mem.wc || mvm_mem.bc ||
               vec_mem.rc || vec_mem.wc || vec_mem.bc || mvm_mem.accepted_ar==mv_ar ||
               vec_mem.accepted_ar==ve_ar || attn_mem.accepted_ar!=at_ar)
                $fatal(1,"Three-port head drain/isolation");
            if(mem.memory[((Y-16)>>4)&32767]!=='1 || mem.memory[((Y+48)>>4)&32767]!=='1 ||
               mvm_mem.memory[((Y-16)>>4)&32767]!=='1 || mvm_mem.memory[((Y+48)>>4)&32767]!=='1 ||
               vec_mem.memory[((Y-16)>>4)&32767]!=='1 || vec_mem.memory[((Y+48)>>4)&32767]!=='1)
                $fatal(1,"Three-port head canaries");
            write_reg('h73c,1); if(irq) $fatal(1,"Three-port head ACK");
        end
        memory_fault=0; mvm_memory_fault=0; vec_fault=0;
        // The diagnostic DMA owns this same port first; the head must wait.
        // Matvec now also writes this memory, so establish a fresh diagnostic fixture.
        for(integer i=0;i<2048;i++) mem.memory[8192+i/4][(i%4)*32+:32]=32'(i+1);
        write_reg('h14,4); ddr_setup(40'h800020000,8192,1); write_reg('h100,1);
        write_reg('h700,1,15,0,2); if(dut.hc_busy) $fatal(1,"Head stole active DDR port");
        write_reg('h200,1,15,0,2); if(dut.mvm_busy) $fatal(1,"Matvec stole active DDR port");
        ddr_wait(0,512);
        // Reset the whole fabric while the head's AXI traffic is active.
        write_reg('h708,X[31:0]); write_reg('h70c,X[39:32]); write_reg('h718,0); write_reg('h71c,3);
        write_reg('h700,1); repeat(20) @(negedge clk); resetn=0;
        repeat(3) @(negedge clk); resetn=1;
        read_reg('h704,got); if(got || irq) $fatal(1,"Head active reset");
        write_reg('h14,2);
    endtask

    task automatic attention_tests;
        localparam logic [39:0] Q=40'h800001000,K=40'h800002000,V=40'h800003000,Y=40'h800005000;
        logic [31:0] got;
        for(integer i=0;i<16;i++) attn_mem.memory[((Q+i*16)>>4)&32767]={8{16'h3f80}};
        for(integer i=0;i<32;i++) begin
            attn_mem.memory[((K+i*16)>>4)&32767]={8{16'h3f80}};
            attn_mem.memory[((V+i*16)>>4)&32767]=i<16 ? {8{16'h4000}} : {8{16'h4080}};
        end
        attn_mem.memory[((Y-16)>>4)&32767]='1; attn_mem.memory[((Y+256)>>4)&32767]='1;
        read_reg('h8,got); if(got!=65535) $fatal(1,"LM-head capability missing");
        write_reg('h408,32'h11223344); write_reg('h408,32'haabbccdd,5);
        read_reg('h408,got); if(got!=32'h11bb33dd) $fatal(1,"Attention address strobes wrong");
        write_reg('h408,Q[31:0]); write_reg('h40c,32'hffffff08);
        read_reg('h40c,got); if(got!=8) $fatal(1,"Attention high address mask wrong");
        write_reg('h410,K[31:0]); write_reg('h414,K[39:32]);
        write_reg('h418,V[31:0]); write_reg('h41c,V[39:32]);
        write_reg('h420,Y[31:0]); write_reg('h424,Y[39:32]);
        write_reg('h428,32'hffff0002); read_reg('h428,got);
        if(got!=2) $fatal(1,"Attention token field wrong");
        write_reg('h42c,0); write_reg('h42c,1,0);
        read_reg('h42c,got); if(got!=0) $fatal(1,"Attention zero-strobe position changed");
        write_reg('h14,32); read_reg('h14,got); if(got!=32) $fatal(1,"Attention IRQ enable wrong");
        write_reg('h400,1,0); read_reg('h404,got); if(got!=0) $fatal(1,"Zero-strobe attention start accepted");
        write_reg('h400,1);
        write_reg('h400,1,15,0,2); // Busy start must return SLVERR.
        write_reg('h42c,1); write_reg('h428,0); write_reg('h408,0);
        wait(irq); read_reg('h404,got);
        if(got!=2 || attn_mem.rc || attn_mem.wc || attn_mem.bc) $fatal(1,"Attention completion/drain failed");
        read_reg('h18,got); if(!(got&32)) $fatal(1,"Attention IRQ source missing");
        read_reg('h434,got); if(got!=80) $fatal(1,"Attention read count wrong");
        read_reg('h438,got); if(got!=16) $fatal(1,"Attention write count wrong");
        read_reg('h430,got); if(got<80) $fatal(1,"Attention cycle count wrong");
        for(integer i=0;i<16;i++)
            if(attn_mem.memory[((Y+i*16)>>4)&32767]!=={8{16'h4000}}) $fatal(1,"Attention latched-position result wrong");
        if(attn_mem.memory[((Y-16)>>4)&32767]!=='1 || attn_mem.memory[((Y+256)>>4)&32767]!=='1)
            $fatal(1,"Attention canary damaged");
        // Reuse the engine without ACK; position 1 averages the two value heads.
        write_reg('h408,Q[31:0]); write_reg('h428,2); write_reg('h400,1);
        wait(irq); read_reg('h404,got); if(got!=2) $fatal(1,"Attention restart failed");
        for(integer i=0;i<16;i++)
            if(attn_mem.memory[((Y+i*16)>>4)&32767]!=={8{16'h4040}}) $fatal(1,"Attention softmax/value result wrong");
        write_reg('h440,1,0); if(!irq) $fatal(1,"Zero-strobe ACK cleared attention IRQ");
        write_reg('h440,1); if(irq) $fatal(1,"Attention ACK did not clear IRQ");
        write_reg('h42c,2); write_reg('h400,1); wait(irq);
        read_reg('h404,got); if(got!=6) $fatal(1,"Invalid attention position not rejected");
        read_reg('h434,got); if(got!=0) $fatal(1,"Rejected attention command read DDR");
        read_reg('h438,got); if(got!=0) $fatal(1,"Rejected attention command wrote DDR");
        write_reg('h440,1); write_reg('h14,3);
    endtask

    initial begin
        #20000000;
        $fatal(1, "Control simulation timeout");
    end
    initial begin
        if (!$value$plusargs("BEATS=%d", beat_count) || !$value$plusargs("PACKETS=%d", packet_count))
            $fatal(1, "Missing vector counts");
        $readmemh("dot_beats.hex", beats, 0, beat_count-1);
        $readmemh("dot_expected.hex", expected, 0, packet_count-1);
        repeat (3) @(negedge clk);
        resetn = 1;
        read_reg(0, value);
        if (value !== 32'h424e5431) $fatal(1, "Wrong ID");
        read_reg(16'h000c, value);
        if (value!==bitnet_board_pkg::PL_CLOCK_HZ) $fatal(1,"Clock contract differs from board configuration");
        write_reg(16'h000c, 0, 15, 0, 2);
        read_reg(16'h000c, value);
        if (value!==bitnet_board_pkg::PL_CLOCK_HZ) $fatal(1,"Read-only clock register changed");
        write_reg(16'h10, 32'h12345678, 15, 0);
        write_reg(16'h10, 32'hffeeddcc, 5, 1);
        read_reg(16'h10, value);
        if (value !== 32'h12ee56cc) $fatal(1, "Byte strobes broken");
        write_reg(16'h10, 0, 0, 2);
        read_reg(16'h10, value);
        if (value !== 32'h12ee56cc) $fatal(1, "Zero strobes changed register");
        write_reg(0, 1, 15, 0, 2);
        read_reg(16'hffff, value, 2);
        read_reg(16'h11, value, 2);
        read_reg(16'h5c, value, 2);
        write_reg(16'h1c, 1);
        if (irq) $fatal(1, "Disabled IRQ asserted");
        write_reg(16'h14, 3);
        if (!irq) $fatal(1, "Software IRQ missing");
        write_reg(16'h18, 1, 0);
        if (!irq) $fatal(1, "Zero strobe cleared IRQ");
        write_reg(16'h18, 1);
        if (irq) $fatal(1, "Software IRQ failed to clear");
        ddr_tests();
        if ($test$plusargs("DDR_ONLY")) begin
            $display("PASS: DDR diagnostic register/IRQ, stalled bursts, wrap, mismatch and invalid commands");
            $finish;
        end
        mvm_tests();
        vec_tests();
        attention_tests();
        decoder_tests();
        head_tests();
        generation_tests();
        for (int beat = 0; beat < beat_count; beat++) begin
            for (int word_index = 0; word_index < 4; word_index++)
                write_reg(16'h40 + 4*word_index, beats[beat][word_index*32 +: 32], 15, beat % 3);
            write_reg(16'h50, beats[beat][159:128]);
            write_reg(16'h54, {30'd0, beats[beat][160], 1'b1});
            if (beats[beat][160]) begin
                read_reg(16'h58, value);
                if (!value[1] || value[2] !== expected[packets][32] || !irq)
                    $fatal(1, "Missing/wrong completion status %0d", packets);
                read_reg(16'h5c, value);
                if (value !== expected[packets][31:0])
                    $fatal(1, "Wrong arithmetic result %0d: %h", packets, value);
                if (irq) $fatal(1, "Completion IRQ failed to clear on result consumption");
                packets++;
            end
        end
        if (packets != packet_count) $fatal(1, "Packet count mismatch");
        // An accepted AW without W must be discarded by reset.
        aw(16'h10);
        resetn = 0;
        repeat (3) @(negedge clk);
        resetn = 1;
        read_reg(16'h10, value);
        if (value !== 0 || irq) $fatal(1, "Reset failed");
        $display("PASS: AXI-Lite register/IRQ/DDR/MVM/vector/attention/LM-head/generation tests and %0d checkpoint-vector packets", packets);
        $finish;
    end
endmodule
