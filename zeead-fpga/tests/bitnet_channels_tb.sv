`timescale 1ns / 1ps
// bitnet_control with per-channel ports (MVM_PORTS>=8, BITNET_CHANNEL_PORTS defined).
// One test memory per channel, each holding the same contiguous image, plus one
// each for the dedicated DDR-test, vector and attention masters. Checks:
//   - port ownership and response gating on every channel and dedicated master;
//   - a matvec through AXI-Lite with every lane active, results checked per
//     owning channel, int8->int32 and (production path) BF16->BF16;
//   - an LM head command with every lane active: argmax, tie rule, captured
//     logits per owning channel;
//   - vector DMA on its own master while the matvec owns the channels;
//   - the DDR test and a two-token attention command on their own masters;
//   - the per-port bandwidth counters and their MMIO block.
// Not covered here: a real layer, the decoder, generation (they need model fixtures
// and one memory shared by all masters, because lanes write results per channel).
module bitnet_channels_tb #(parameter integer CHANNELS=16, SHARED_QUANT=1, GROUP_HEADS=2);
    localparam integer AB=19, MASK=(1<<AB)-1;
    logic clk=0, resetn=0;
    always #5 clk=~clk;
    logic [15:0] s_axi_awaddr=0, s_axi_araddr=0;
    logic [31:0] s_axi_wdata=0, s_axi_rdata;
    logic [3:0] s_axi_wstrb=0;
    logic s_axi_awvalid=0, s_axi_awready, s_axi_wvalid=0, s_axi_wready;
    logic s_axi_bvalid, s_axi_bready=0, s_axi_arvalid=0, s_axi_arready, s_axi_rvalid, s_axi_rready=0;
    logic [1:0] s_axi_bresp, s_axi_rresp;
    logic irq;
`define AXI_NETS(P,D) \
    logic [39:0] P``araddr D, P``awaddr D; logic [7:0] P``arlen D, P``awlen D; \
    logic [2:0] P``arsize D, P``awsize D, P``arprot D, P``awprot D; \
    logic [1:0] P``arburst D, P``awburst D, P``rresp D, P``bresp D; \
    logic [5:0] P``arid D, P``awid D, P``rid D, P``bid D; \
    logic [3:0] P``arcache D, P``awcache D, P``arqos D, P``awqos D; \
    logic P``arlock D, P``awlock D, P``arvalid D, P``arready D, P``rlast D, P``rvalid D, P``rready D; \
    logic P``awvalid D, P``awready D, P``wlast D, P``wvalid D, P``wready D, P``bvalid D, P``bready D; \
    logic [127:0] P``rdata D, P``wdata D; logic [15:0] P``wstrb D;
`define AXI_MEM(P,I) \
    .araddr(P``araddr I),.arlen(P``arlen I),.arsize(P``arsize I),.arburst(P``arburst I),.arid(P``arid I), \
    .arcache(P``arcache I),.arprot(P``arprot I),.arlock(P``arlock I),.arqos(P``arqos I),.arvalid(P``arvalid I), \
    .arready(P``arready I),.rdata(P``rdata I),.rresp(P``rresp I),.rid(P``rid I),.rlast(P``rlast I), \
    .rvalid(P``rvalid I),.rready(P``rready I),.awaddr(P``awaddr I),.awlen(P``awlen I),.awsize(P``awsize I), \
    .awburst(P``awburst I),.awid(P``awid I),.awcache(P``awcache I),.awprot(P``awprot I),.awlock(P``awlock I), \
    .awqos(P``awqos I),.awvalid(P``awvalid I),.awready(P``awready I),.wdata(P``wdata I),.wstrb(P``wstrb I), \
    .wlast(P``wlast I),.wvalid(P``wvalid I),.wready(P``wready I),.bresp(P``bresp I),.bid(P``bid I), \
    .bvalid(P``bvalid I),.bready(P``bready I)
`define AXI_DUT(P) \
    .P``araddr(P``araddr),.P``arlen(P``arlen),.P``arsize(P``arsize),.P``arburst(P``arburst),.P``arid(P``arid), \
    .P``arcache(P``arcache),.P``arprot(P``arprot),.P``arlock(P``arlock),.P``arqos(P``arqos),.P``arvalid(P``arvalid), \
    .P``arready(P``arready),.P``rdata(P``rdata),.P``rresp(P``rresp),.P``rid(P``rid),.P``rlast(P``rlast), \
    .P``rvalid(P``rvalid),.P``rready(P``rready),.P``awaddr(P``awaddr),.P``awlen(P``awlen),.P``awsize(P``awsize), \
    .P``awburst(P``awburst),.P``awid(P``awid),.P``awcache(P``awcache),.P``awprot(P``awprot),.P``awlock(P``awlock), \
    .P``awqos(P``awqos),.P``awvalid(P``awvalid),.P``awready(P``awready),.P``wdata(P``wdata),.P``wstrb(P``wstrb), \
    .P``wlast(P``wlast),.P``wvalid(P``wvalid),.P``wready(P``wready),.P``bresp(P``bresp),.P``bid(P``bid), \
    .P``bvalid(P``bvalid),.P``bready(P``bready)
    `AXI_NETS(m_axi_,)
    `AXI_NETS(mvm_axi_,)
    `AXI_NETS(vec_axi_,)
    `AXI_NETS(attn_axi_,)
    `AXI_NETS(ch_axi_,[CHANNELS])
    logic [1:0] ch_fault [CHANNELS];
    // When set, the memories are detached and the test drives every response itself.
    logic manual=0;
    logic man_ready=0, man_valid=0;
    `AXI_NETS(mm_,)
    `AXI_NETS(vm_,)
    `AXI_NETS(am_,)
    `AXI_NETS(cm_,[CHANNELS])
`define TO_MEM(M,P,I) \
    assign M``araddr I=P``araddr I; assign M``arlen I=P``arlen I; assign M``arsize I=P``arsize I; \
    assign M``arburst I=P``arburst I; assign M``arid I=P``arid I; assign M``arcache I=P``arcache I; \
    assign M``arprot I=P``arprot I; assign M``arlock I=P``arlock I; assign M``arqos I=P``arqos I; \
    assign M``arvalid I=P``arvalid I && !manual; assign M``rready I=P``rready I && !manual; \
    assign M``awaddr I=P``awaddr I; assign M``awlen I=P``awlen I; assign M``awsize I=P``awsize I; \
    assign M``awburst I=P``awburst I; assign M``awid I=P``awid I; assign M``awcache I=P``awcache I; \
    assign M``awprot I=P``awprot I; assign M``awlock I=P``awlock I; assign M``awqos I=P``awqos I; \
    assign M``awvalid I=P``awvalid I && !manual; assign M``wdata I=P``wdata I; assign M``wstrb I=P``wstrb I; \
    assign M``wlast I=P``wlast I; assign M``wvalid I=P``wvalid I && !manual; assign M``bready I=P``bready I && !manual; \
    assign P``arready I=manual ? man_ready : M``arready I; assign P``awready I=manual ? man_ready : M``awready I; \
    assign P``wready I=manual ? man_ready : M``wready I; assign P``rvalid I=manual ? man_valid : M``rvalid I; \
    assign P``bvalid I=manual ? man_valid : M``bvalid I; assign P``rdata I=manual ? 128'habcd : M``rdata I; \
    assign P``rresp I=manual ? 2'b10 : M``rresp I; assign P``rid I=manual ? 6'h2a : M``rid I; \
    assign P``rlast I=manual ? 1'b1 : M``rlast I; assign P``bresp I=manual ? 2'b01 : M``bresp I; \
    assign P``bid I=manual ? 6'h15 : M``bid I;
    `TO_MEM(mm_,m_axi_,)
    `TO_MEM(vm_,vec_axi_,)
    `TO_MEM(am_,attn_axi_,)
    axi_test_memory #(.ADDRESS_BITS(AB)) mem(.clk(clk),.resetn(resetn),.fault(2'b00),`AXI_MEM(mm_,));
    axi_test_memory #(.ADDRESS_BITS(AB)) vec_mem(.clk(clk),.resetn(resetn),.fault(2'b00),`AXI_MEM(vm_,));
    axi_test_memory #(.ADDRESS_BITS(AB)) attn_mem(.clk(clk),.resetn(resetn),.fault(2'b00),`AXI_MEM(am_,));
    // The unused KV260 matvec master must stay silent in this mode.
    assign mvm_axi_arready=1; assign mvm_axi_awready=1; assign mvm_axi_wready=1;
    assign mvm_axi_rvalid=0; assign mvm_axi_bvalid=0; assign mvm_axi_rdata=0; assign mvm_axi_rresp=0;
    assign mvm_axi_rid=0; assign mvm_axi_rlast=0; assign mvm_axi_bresp=0; assign mvm_axi_bid=0;
    always @(posedge clk) if(resetn && (mvm_axi_arvalid!==0 || mvm_axi_awvalid!==0 || mvm_axi_wvalid!==0))
        $fatal(1,"mvm_axi must be idle with per-channel ports");
    // Per-channel memory contents are reached through these arrays of handles.
    integer ch_accepted_ar [CHANNELS], ch_accepted_aw [CHANNELS], ch_pending [CHANNELS];
    logic [127:0] peek_value [CHANNELS];
    integer peek_index=0;
    logic poke_strobe=0; integer poke_channel=-1, poke_index=0; logic [127:0] poke_value=0;
    for(genvar c=0;c<CHANNELS;c++) begin : channel
        `TO_MEM(cm_,ch_axi_,[c])
        axi_test_memory #(.ADDRESS_BITS(AB)) mem(.clk(clk),.resetn(resetn),.fault(ch_fault[c]),`AXI_MEM(cm_,[c]));
        always @(posedge clk) begin
            ch_accepted_ar[c]=mem.accepted_ar; ch_accepted_aw[c]=mem.accepted_aw; ch_pending[c]=mem.rc+mem.wc+mem.bc;
        end
        assign peek_value[c]=mem.memory[peek_index];
        // poke_channel -1 writes every channel (the contiguous image); else one.
        always @(poke_strobe) if(poke_channel<0 || poke_channel==c) mem.memory[poke_index]=poke_value;
    end
    initial for(int c=0;c<CHANNELS;c++) ch_fault[c]=0;
    task automatic poke(input integer ch,input integer index,input logic [127:0] value);
        poke_channel=ch; poke_index=index&MASK; poke_value=value; poke_strobe=!poke_strobe; #0.001;
    endtask
    function automatic integer beat(input logic [39:0] address); return (address>>4)&MASK; endfunction
    task automatic peek(input integer index); peek_index=index&MASK; #0.001; endtask

    bitnet_control #(.GROUP_HEADS(GROUP_HEADS),.MVM_PORTS(CHANNELS),.SHARED_QUANT(SHARED_QUANT)) dut(
        .clk(clk),.resetn(resetn),
        .s_axi_awaddr(s_axi_awaddr),.s_axi_awprot(3'd0),.s_axi_awvalid(s_axi_awvalid),.s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata),.s_axi_wstrb(s_axi_wstrb),.s_axi_wvalid(s_axi_wvalid),.s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp),.s_axi_bvalid(s_axi_bvalid),.s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr),.s_axi_arprot(3'd0),.s_axi_arvalid(s_axi_arvalid),.s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata),.s_axi_rresp(s_axi_rresp),.s_axi_rvalid(s_axi_rvalid),.s_axi_rready(s_axi_rready),
        .irq(irq),
        `AXI_DUT(m_axi_), `AXI_DUT(mvm_axi_), `AXI_DUT(vec_axi_), `AXI_DUT(attn_axi_), `AXI_DUT(ch_axi_)
    );

    task automatic write_reg(input [15:0] address, input [31:0] data, input [1:0] response=0);
        @(negedge clk);
        s_axi_awaddr=address; s_axi_awvalid=1; s_axi_wdata=data; s_axi_wstrb=15; s_axi_wvalid=1;
        fork
            begin do @(posedge clk); while(!s_axi_awready); @(negedge clk); s_axi_awvalid=0; end
            begin do @(posedge clk); while(!s_axi_wready); @(negedge clk); s_axi_wvalid=0; end
        join
        wait(s_axi_bvalid);
        @(negedge clk);
        if(s_axi_bresp!==response) $fatal(1,"Write response %h at %h, expected %h",s_axi_bresp,address,response);
        s_axi_bready=1; @(negedge clk); s_axi_bready=0;
    endtask
    task automatic read_reg(input [15:0] address, output [31:0] data, input [1:0] response=0);
        @(negedge clk);
        s_axi_araddr=address; s_axi_arvalid=1;
        do @(posedge clk); while(!s_axi_arready);
        @(negedge clk); s_axi_arvalid=0;
        wait(s_axi_rvalid);
        @(negedge clk);
        data=s_axi_rdata;
        if(s_axi_rresp!==response) $fatal(1,"Read response %h at %h, expected %h",s_axi_rresp,address,response);
        s_axi_rready=1; @(negedge clk); s_axi_rready=0;
    endtask
    task automatic expect_reg(input [15:0] address, input [31:0] value, input string what);
        logic [31:0] got;
        read_reg(address,got);
        if(got!==value) $fatal(1,"%s: register %h is %0d (%h), expected %0d",what,address,got,got,value);
    endtask
    task automatic poll(input [15:0] address, output [31:0] status, input integer limit=200000);
        integer polls=0;
        do begin read_reg(address,status); polls++; end while(!status[1] && polls<limit);
        if(!status[1]) $fatal(1,"Timeout waiting on %h, status %h",address,status);
    endtask
    task automatic drained(input string what);
        for(int c=0;c<CHANNELS;c++) if(ch_pending[c]) $fatal(1,"%s: channel %0d completed prior its traffic drained",what,c);
    endtask

    // ---------------------------------------------------------------- ownership
    // Same method as head4_ownership_tb, on every channel and dedicated master.
    logic own_head=0, own_matvec=0;
    task automatic ownership_tests;
        manual=1; man_ready=1; man_valid=1;
        force dut.hc_axi_arvalid='{default:1}; force dut.hc_axi_awvalid='{default:1};
        force dut.hc_axi_wvalid='{default:1}; force dut.hc_axi_rready='{default:1}; force dut.hc_axi_bready='{default:1};
        force dut.mv_axi_arvalid='{default:1}; force dut.mv_axi_awvalid='{default:1};
        force dut.mv_axi_wvalid='{default:1}; force dut.mv_axi_rready='{default:0}; force dut.mv_axi_bready='{default:0};
        force dut.hc_axi_araddr='{default:40'h100}; force dut.hc_axi_awaddr='{default:40'h200};
        force dut.hc_axi_wdata='{default:128'h1234};
        force dut.mv_axi_araddr='{default:40'h300}; force dut.mv_axi_awaddr='{default:40'h400};
        force dut.mv_axi_wdata='{default:128'h5678};
        force dut.ve_axi_araddr=40'h500; force dut.ve_axi_arvalid=1; force dut.ve_axi_wdata=128'h9abc;
        force dut.ae_axi_araddr=40'h600; force dut.ae_axi_arvalid=1; force dut.ae_axi_wdata=128'hdef0;
        force dut.dd_axi_araddr=40'h700; force dut.dd_axi_arvalid=1;
        force dut.hc_busy=own_head; force dut.mvm_busy=own_matvec;
        for(int owner=0;owner<4;owner++) begin
            // owner 0: head busy. 1: matvec busy. 2: both idle. 3: both busy, which the
            // command gating never allows; the head must still win outright.
            own_head=owner==0 || owner==3; own_matvec=owner==1 || owner==3;
            #1;
            for(int c=0;c<CHANNELS;c++) begin
                if(own_head ? (ch_axi_araddr[c]!==40'h100 || ch_axi_awaddr[c]!==40'h200 || ch_axi_wdata[c]!==128'h1234 ||
                               ch_axi_rready[c]!==1 || ch_axi_bready[c]!==1)
                            : (ch_axi_araddr[c]!==40'h300 || ch_axi_awaddr[c]!==40'h400 || ch_axi_wdata[c]!==128'h5678 ||
                               ch_axi_rready[c]!==0 || ch_axi_bready[c]!==0))
                    $fatal(1,"Channel %0d requests come from the wrong engine (owner case %0d)",c,owner);
                if(dut.hc_axi_arready[c]!==own_head || dut.hc_axi_rvalid[c]!==own_head || dut.hc_axi_awready[c]!==own_head ||
                   dut.hc_axi_wready[c]!==own_head || dut.hc_axi_bvalid[c]!==own_head)
                    $fatal(1,"Channel %0d head response gating (owner case %0d)",c,owner);
                if(dut.mv_axi_arready[c]!==(own_matvec && !own_head) || dut.mv_axi_rvalid[c]!==(own_matvec && !own_head) || dut.mv_axi_awready[c]!==(own_matvec && !own_head) ||
                   dut.mv_axi_wready[c]!==(own_matvec && !own_head) || dut.mv_axi_bvalid[c]!==(own_matvec && !own_head))
                    $fatal(1,"Channel %0d matvec response gating (owner case %0d)",c,owner);
                if(dut.hc_axi_rdata[c]!==128'habcd || dut.mv_axi_rdata[c]!==128'habcd || dut.hc_axi_rresp[c]!==2'b10 ||
                   dut.mv_axi_rresp[c]!==2'b10 || dut.hc_axi_rid[c]!==6'h2a || dut.mv_axi_rid[c]!==6'h2a ||
                   dut.hc_axi_rlast[c]!==1 || dut.mv_axi_rlast[c]!==1 || dut.hc_axi_bresp[c]!==2'b01 ||
                   dut.mv_axi_bresp[c]!==2'b01 || dut.hc_axi_bid[c]!==6'h15 || dut.mv_axi_bid[c]!==6'h15)
                    $fatal(1,"Channel %0d response payload",c);
            end
            // The dedicated masters never change hands.
            if(vec_axi_araddr!==40'h500 || !vec_axi_arvalid || vec_axi_wdata!==128'h9abc ||
               dut.ve_axi_arready!==1 || dut.ve_axi_rvalid!==1 || dut.ve_axi_bvalid!==1 || dut.ve_axi_rdata!==128'habcd)
                $fatal(1,"vec_axi is not dedicated to the vector DMA (owner case %0d)",owner);
            if(attn_axi_araddr!==40'h600 || !attn_axi_arvalid || attn_axi_wdata!==128'hdef0 ||
               dut.ae_axi_arready!==1 || dut.ae_axi_rvalid!==1 || dut.ae_axi_bvalid!==1 || dut.ae_axi_rdata!==128'habcd)
                $fatal(1,"attn_axi is not dedicated to attention (owner case %0d)",owner);
            if(m_axi_araddr!==40'h700 || !m_axi_arvalid) $fatal(1,"m_axi is not dedicated to the DDR test (owner case %0d)",owner);
            if(mvm_axi_arvalid!==0 || mvm_axi_awvalid!==0 || mvm_axi_wvalid!==0 || mvm_axi_rready!==0)
                $fatal(1,"mvm_axi is not idle");
        end
        release dut.hc_busy; release dut.mvm_busy;
        release dut.hc_axi_arvalid; release dut.hc_axi_awvalid; release dut.hc_axi_wvalid; release dut.hc_axi_rready;
        release dut.hc_axi_bready; release dut.mv_axi_arvalid; release dut.mv_axi_awvalid; release dut.mv_axi_wvalid;
        release dut.mv_axi_rready; release dut.mv_axi_bready; release dut.hc_axi_araddr; release dut.hc_axi_awaddr;
        release dut.hc_axi_wdata; release dut.mv_axi_araddr; release dut.mv_axi_awaddr; release dut.mv_axi_wdata;
        release dut.ve_axi_araddr; release dut.ve_axi_arvalid; release dut.ve_axi_wdata;
        release dut.ae_axi_araddr; release dut.ae_axi_arvalid; release dut.ae_axi_wdata;
        release dut.dd_axi_araddr; release dut.dd_axi_arvalid;
        manual=0; man_ready=0; man_valid=0;
        $display("ownership: %0d channels and three dedicated masters",CHANNELS);
    endtask

    // ------------------------------------------------------------------ matvec
    localparam logic [39:0] MA=40'h800000000, MW=40'h800010000, MR=40'h800080000;
    localparam logic [39:0] VA=40'h800102000, VB=40'h800103000, VY=40'h800104000;
    localparam integer VLEN=128;
    // mode 0: int8 activations, int32 results (four rows per result beat).
    // mode 6: BF16 activations through the quantizer, BF16 results (eight per beat).
    // with_vector also runs a vector addition on vec_axi while the matvec is busy,
    // and opens a bandwidth window around the command.
    task automatic matvec_test(input integer mode,input integer rows,input bit with_vector);
        localparam integer ROW_BEATS=32;
        logic [15:0] quant_expected[0:2]='{16'hbf00,16'h0000,16'h3f00};
        integer per_beat=(mode&2) ? 8 : 4;
        integer beats=(rows+per_beat-1)/per_beat;
        integer lane_rows=((beats+CHANNELS-1)/CHANNELS)*per_beat;
        integer active=(rows+lane_rows-1)/lane_rows;
        integer sum,code,owner,sum_reads,sum_writes;
        logic [31:0] status,got,left_right;
        logic [127:0] word;
        logic [15:0] left,right;
        integer before_ar[CHANNELS];
        if(bitnet_model_pkg::MODEL_ABI!=2) $fatal(1,"This test packs radix-3 weights (MODEL_ABI 2)");
        for(int i=0;i<2560/((mode&4) ? 8 : 16);i++) begin
            word=0;
            if(mode&4) word={8{16'h3f80}};
            else for(int k=0;k<16;k++) word[k*8+:8]=((i*16+k)%64)-32;
            poke(-1,beat(MA)+i,word);
        end
        for(int row=0;row<rows;row++) for(int i=0;i<ROW_BEATS;i++) begin
            word=0;
            for(int col=i*80;col<i*80+80;col++) word[((col/5)%16)*8+:8]+=(col+row)%3*(3**(col%5));
            poke(-1,beat(MW)+row*ROW_BEATS+i,word);
        end
        for(int i=-1;i<=beats;i++) poke(-1,beat(MR)+i,'1);
        write_reg('h14,with_vector ? 24 : 8);
        write_reg('h240,32'h3f0001fd); write_reg('h23c,mode);
        write_reg('h208,MA[31:0]); write_reg('h20c,MA[39:32]);
        write_reg('h210,MW[31:0]); write_reg('h214,MW[39:32]);
        write_reg('h218,MR[31:0]); write_reg('h21c,MR[39:32]);
        write_reg('h220,{16'(rows),16'd2560});
        for(int c=0;c<CHANNELS;c++) before_ar[c]=ch_accepted_ar[c];
        if(with_vector) begin
            for(int i=0;i<VLEN/8;i++) for(int k=0;k<8;k++) begin
                vec_mem.memory[beat(VA)+i][k*16+:16]=16'h3f80+8*i+k;
                vec_mem.memory[beat(VB)+i][k*16+:16]=16'hbf00+i-k;
            end
            vec_mem.memory[beat(VY)-1]='1; vec_mem.memory[beat(VY)+VLEN/8]='1;
            write_reg('h308,VA[31:0]); write_reg('h30c,VA[39:32]); write_reg('h310,VB[31:0]); write_reg('h314,VB[39:32]);
            write_reg('h318,VY[31:0]); write_reg('h31c,VY[39:32]); write_reg('h320,VLEN); write_reg('h324,32'h3727c5ac);
            // Count this command's beats on every monitored port.
            force dut.bandwidth.start=1; @(negedge clk); release dut.bandwidth.start; force dut.bandwidth.active=1;
        end
        write_reg('h200,1);
        write_reg('h200,1,2); // busy matvec refuses a second command
        if(!dut.mvm_busy) $fatal(1,"Matvec did not start");
        if(with_vector) begin
            // With per-channel ports the vector DMA has its own master, so it may
            // run while the matvec owns the channels (the KV260 mapping refuses this).
            write_reg('h300,{28'd0,3'd1,1'b1});
            if(!dut.mvm_busy) $fatal(1,"Matvec finished prior the vector command could overlap it");
            if(!dut.vec_busy && !dut.vec_done) $fatal(1,"Vector DMA did not start beside the matvec");
            write_reg('h100,1,2); // the DDR test is still refused while the matvec runs
        end
        poll('h204,status);
        if(status!==2 || !irq) $fatal(1,"Matvec mode %0d rows %0d completion %h",mode,rows,status);
        drained("matvec");
        for(int row=0;row<rows;row++) begin
            owner=row/lane_rows;
            peek(beat(MR)+row/per_beat);
            if(mode&2) begin
                if(peek_value[owner][(row%8)*16+:16]!==quant_expected[row%3])
                    $fatal(1,"Matvec BF16 result row %0d on channel %0d: %h",row,owner,peek_value[owner][(row%8)*16+:16]);
            end else begin
                sum=0;
                for(int col=0;col<2560;col++) begin code=(col+row)%3; sum+=((col%64)-32)*(code-1); end
                if(peek_value[owner][(row%4)*32+:32]!==32'(sum))
                    $fatal(1,"Matvec result row %0d on channel %0d: %h expected %h",row,owner,peek_value[owner][(row%4)*32+:32],32'(sum));
            end
            for(int c=0;c<CHANNELS;c++) if(c!=owner && peek_value[c]!=='1)
                $fatal(1,"Matvec row %0d (channel %0d) was also written on channel %0d",row,owner,c);
        end
        for(int c=0;c<CHANNELS;c++) begin
            peek(beat(MR)-1); if(peek_value[c]!=='1) $fatal(1,"Matvec low canary, channel %0d",c);
            peek(beat(MR)+beats); if(peek_value[c]!=='1) $fatal(1,"Matvec high canary, channel %0d",c);
            if(c>=active && ch_accepted_ar[c]!=before_ar[c])
                $fatal(1,"Idle matvec lane %0d issued reads",c);
            if(c<active && ch_accepted_ar[c]==before_ar[c]) $fatal(1,"Matvec lane %0d read nothing from its channel (%0d reads before, %0d after, %0d writes)",c,before_ar[c],ch_accepted_ar[c],ch_accepted_aw[c]);
        end
        expect_reg('h22c,beats,"matvec write beats");
        if(with_vector) begin
            poll('h304,status);
            if(status!==2) $fatal(1,"Vector completion beside matvec: %h",status);
            for(int i=0;i<VLEN/8;i++) for(int k=0;k<8;k++) begin
                left=vec_mem.memory[beat(VA)+i][k*16+:16]; right=vec_mem.memory[beat(VB)+i][k*16+:16];
                left_right=$shortrealtobits($bitstoshortreal({left,16'd0})+$bitstoshortreal({right,16'd0}));
                left_right=left_right+32'h7fff+{31'd0,left_right[16]};
                if(vec_mem.memory[beat(VY)+i][k*16+:16]!==left_right[31:16]) $fatal(1,"Vector result %0d beside matvec",i*8+k);
            end
            if(vec_mem.memory[beat(VY)-1]!=='1 || vec_mem.memory[beat(VY)+VLEN/8]!=='1) $fatal(1,"Vector canary");
            write_reg('h338,1);
            release dut.bandwidth.active; repeat(4) @(negedge clk);
            // Per-port counters: the new block at 0x0a00 (0x20 per port: channels,
            // then vec_axi, then attn_axi), and the first four also at 0x0920.
            expect_reg('h090c,CHANNELS+2,"bandwidth port count");
            sum_reads=0; sum_writes=0;
            for(int c=0;c<CHANNELS;c++) begin
                read_reg(16'h0a00+16'(c*32),got); sum_reads+=got;
                if((c<active)!=(got!=0)) $fatal(1,"Bandwidth: channel %0d counted %0d read beats, lane active %0d",c,got,c<active);
                if(c<4) expect_reg(16'h0920+16'(c*32),got,"bandwidth legacy block");
                read_reg(16'h0a04+16'(c*32),got); sum_writes+=got;
                if(got!==32'(c<active)) $fatal(1,"Bandwidth: channel %0d write beats %0d",c,got);
            end
            read_reg('h228,got);
            if(got!==32'(sum_reads)) $fatal(1,"Bandwidth: channel read beats %0d, matvec counted %0d",sum_reads,got);
            expect_reg(16'h0a00+16'(CHANNELS*32),2*VLEN/8,"bandwidth vec_axi read beats");
            expect_reg(16'h0a04+16'(CHANNELS*32),VLEN/8,"bandwidth vec_axi write beats");
            expect_reg(16'h0a00+16'((CHANNELS+1)*32),0,"bandwidth attn_axi read beats");
            read_reg(16'h0a00+16'((CHANNELS+2)*32),got,2); // one past the last port
        end
        write_reg('h238,1);
        if(irq) $fatal(1,"Matvec ack");
        write_reg('h14,0);
        $display("matvec: mode %0d, %0d rows, %0d of %0d lanes active%s",mode,rows,active,CHANNELS,with_vector ? ", vector DMA alongside" : "");
    endtask

    // ----------------------------------------------------------------- LM head
    localparam logic [39:0] HX=40'(bitnet_board_pkg::SCRATCH_BASE+'h40000), HY=40'(bitnet_board_pkg::SCRATCH_BASE+'h50000);
    localparam logic [39:0] HW=40'(bitnet_board_pkg::DDR_BASE+bitnet_layer_pkg::EMBEDDING_OFFSET);
    // Rows are -1 (row 0), 2 everywhere else, and 4 on the two rows given. The hidden
    // vector is all ones, so the logits are -2560, 5120 and 10240 exactly.
    task automatic head_test(input integer rows,input integer high_a,input integer high_b,input integer fault_lane);
        integer groups=rows>>3, quotient=groups/CHANNELS, remainder=groups%CHANNELS;
        integer first[CHANNELS], count[CHANNELS];
        integer cursor=0, expected_token, writes=0, owner, active=0;
        logic [31:0] status,got;
        logic [15:0] want;
        integer before_vec=vec_mem.accepted_ar, before_attn=attn_mem.accepted_ar, before_m=mem.accepted_ar;
        for(int c=0;c<CHANNELS;c++) begin
            first[c]=cursor;
            count[c]=rows<=8 ? (c==0 ? rows : 0) : c==CHANNELS-1 ? rows-cursor : (quotient+(c<remainder))*8;
            cursor+=count[c];
            writes+=(count[c]+7)/8; active+=count[c]!=0;
        end
        for(int i=0;i<320;i++) poke(-1,beat(HX)+i,{8{16'h3f80}});
        for(int row=0;row<rows;row++) for(int i=0;i<320;i++)
            poke(-1,beat(HW)+row*320+i,row==0 ? {8{16'hbf80}} : (row==high_a || row==high_b) ? {8{16'h4080}} : {8{16'h4000}});
        for(int i=-1;i<=(rows+7)/8;i++) poke(-1,beat(HY)+i,'1);
        for(int c=0;c<CHANNELS;c++) ch_fault[c]=c==fault_lane ? 2'd1 : 2'd0;
        write_reg('h14,256);
        write_reg('h708,HX[31:0]); write_reg('h70c,HX[39:32]); write_reg('h710,HY[31:0]); write_reg('h714,HY[39:32]);
        write_reg('h718,0); write_reg('h71c,rows);
        write_reg('h700,3);
        if(!dut.hc_busy) $fatal(1,"Head did not start");
        // The head owns every channel: the matvec is refused. Vector and attention
        // commands are still refused under a parent command, as on the KV260.
        write_reg('h200,1,2); write_reg('h300,1,2); write_reg('h400,1,2); write_reg('h100,1,2);
        poll('h704,status);
        for(int c=0;c<CHANNELS;c++) ch_fault[c]=0;
        drained("head");
        if(fault_lane>=0) begin
            if(status!==32'd10 || !irq) $fatal(1,"Head with a read fault on lane %0d: status %h",fault_lane,status);
            expect_reg('h724,32'hffffffff,"head token after a fault");
        end else begin
            if(status!==2 || !irq) $fatal(1,"Head completion %h (%0d rows)",status,rows);
            expected_token=high_a>=0 ? (high_b>=0 && high_b<high_a ? high_b : high_a) : (rows>1 ? 1 : 0);
            expect_reg('h724,expected_token,"head token");
            expect_reg('h728,high_a>=0 ? 32'h4620 : rows>1 ? 32'h45a0 : 32'hc520,"head winning logit");
            expect_reg('h72c,320*(active+rows),"head read beats");
            expect_reg('h730,writes,"head write beats");
            expect_reg('h734,rows,"head rows");
            for(int row=0;row<rows;row++) begin
                owner=0; for(int c=0;c<CHANNELS;c++) if(count[c]!=0 && row>=first[c]) owner=c;
                want=row==0 ? 16'hc520 : (row==high_a || row==high_b) ? 16'h4620 : 16'h45a0;
                peek(beat(HY)+row/8);
                if(peek_value[owner][(row%8)*16+:16]!==want)
                    $fatal(1,"Head logit row %0d on channel %0d: %h expected %h",row,owner,peek_value[owner][(row%8)*16+:16],want);
                for(int c=0;c<CHANNELS;c++) if(c!=owner && peek_value[c]!=='1)
                    $fatal(1,"Head row %0d (channel %0d) was also written on channel %0d",row,owner,c);
            end
            for(int c=0;c<CHANNELS;c++) begin
                peek(beat(HY)-1); if(peek_value[c]!=='1) $fatal(1,"Head low canary, channel %0d",c);
                peek(beat(HY)+(rows+7)/8); if(peek_value[c]!=='1) $fatal(1,"Head high canary, channel %0d",c);
            end
        end
        if(vec_mem.accepted_ar!=before_vec || attn_mem.accepted_ar!=before_attn || mem.accepted_ar!=before_m)
            $fatal(1,"Head traffic appeared on a dedicated master");
        write_reg('h73c,1);
        if(irq) $fatal(1,"Head ack");
        write_reg('h14,0);
        $display("head: %0d rows, %0d of %0d lanes active, high rows %0d %0d, fault lane %0d",rows,active,CHANNELS,high_a,high_b,fault_lane);
    endtask

    // ---------------------------------------------------------------- DDR test
    task automatic ddr_test;
        localparam logic [39:0] DA=40'h800200000;
        logic [31:0] status;
        integer prior[CHANNELS];
        for(int c=0;c<CHANNELS;c++) prior[c]=ch_accepted_ar[c]+ch_accepted_aw[c];
        write_reg('h14,4);
        write_reg('h108,DA[31:0]); write_reg('h10c,DA[39:32]); write_reg('h110,4096); write_reg('h114,32'h1000);
        write_reg('h100,2); poll('h104,status);
        if(status!==2) $fatal(1,"DDR write status %h",status);
        for(int i=0;i<1024;i++) if(mem.memory[beat(DA)+i/4][(i%4)*32+:32]!==32'h1000+i) $fatal(1,"DDR pattern word %0d",i);
        write_reg('h130,1);
        write_reg('h100,1); poll('h104,status);
        if(status!==2) $fatal(1,"DDR verify status %h",status);
        write_reg('h130,1); write_reg('h14,0);
        for(int c=0;c<CHANNELS;c++) if(prior[c]!=ch_accepted_ar[c]+ch_accepted_aw[c]) $fatal(1,"DDR test traffic on channel %0d",c);
        $display("ddr test: on m_axi only");
    endtask

    // --------------------------------------------------------------- attention
    // One query against two cached tokens, as in bitnet_control_tb: position 0 sees
    // only the first value (2.0), position 1 averages 2.0 and 4.0.
    task automatic attention_test;
        localparam logic [39:0] Q=40'h800301000,K=40'h800302000,V=40'h800303000,Y=40'h800305000;
        logic [31:0] status;
        integer prior[CHANNELS];
        for(int c=0;c<CHANNELS;c++) prior[c]=ch_accepted_ar[c]+ch_accepted_aw[c];
        for(int i=0;i<16;i++) attn_mem.memory[beat(Q)+i]={8{16'h3f80}};
        for(int i=0;i<32;i++) begin
            attn_mem.memory[beat(K)+i]={8{16'h3f80}};
            attn_mem.memory[beat(V)+i]=i<16 ? {8{16'h4000}} : {8{16'h4080}};
        end
        attn_mem.memory[beat(Y)-1]='1; attn_mem.memory[beat(Y)+16]='1;
        write_reg('h14,32);
        write_reg('h408,Q[31:0]); write_reg('h40c,Q[39:32]); write_reg('h410,K[31:0]); write_reg('h414,K[39:32]);
        write_reg('h418,V[31:0]); write_reg('h41c,V[39:32]); write_reg('h420,Y[31:0]); write_reg('h424,Y[39:32]);
        for(int position=0;position<2;position++) begin
            write_reg('h428,2); write_reg('h42c,position);
            write_reg('h400,1);
            write_reg('h400,1,2);
            poll('h404,status);
            if(status!==2 || !irq || attn_mem.rc || attn_mem.wc || attn_mem.bc) $fatal(1,"Attention completion %h",status);
            for(int i=0;i<16;i++) if(attn_mem.memory[beat(Y)+i]!=={8{position ? 16'h4040 : 16'h4000}})
                $fatal(1,"Attention result at position %0d, beat %0d",position,i);
            write_reg('h440,1);
        end
        if(attn_mem.memory[beat(Y)-1]!=='1 || attn_mem.memory[beat(Y)+16]!=='1) $fatal(1,"Attention canary");
        for(int c=0;c<CHANNELS;c++) if(prior[c]!=ch_accepted_ar[c]+ch_accepted_aw[c]) $fatal(1,"Attention traffic on channel %0d",c);
        write_reg('h14,0);
        $display("attention: on attn_axi only");
    endtask

    initial begin
        repeat(4) @(negedge clk);
        resetn=1;
        repeat(4) @(negedge clk);
        ddr_test();
        attention_test();
        // Every lane active with one result beat each; then fewer rows than lanes;
        // then several beats per lane with the tail lanes idle.
        matvec_test(0,4*CHANNELS-1,1);
        matvec_test(0,5,1);
        matvec_test(0,8*CHANNELS+3,0);
        matvec_test(6,8*CHANNELS-1,0);
        matvec_test(6,11,0);
        // Every lane active (the last takes the tail); winner in the last lane,
        // in the first, a tie across lanes (the earlier row wins), no high row,
        // a single lane, and a read fault on a middle lane.
        head_test(8*CHANNELS+3,8*CHANNELS+1,-1,-1);
        head_test(8*CHANNELS+3,3,-1,-1);
        head_test(8*CHANNELS+3,8*(CHANNELS-1)+2,8*5+6,-1);
        head_test(16*CHANNELS+8*(CHANNELS/2)+5,-1,-1,-1);
        head_test(7,5,-1,-1);
        head_test(8*CHANNELS+3,9,-1,CHANNELS/2);
        // The matvec must still work after the head has used the same channels.
        matvec_test(0,4*CHANNELS-1,0);
        // Last, because it forces engine outputs: nothing may run after it.
        ownership_tests();
        $display("PASS: %0d-channel bitnet_control ownership, matvec, LM head, vector, attention, DDR test and bandwidth MMIO",CHANNELS);
        $finish;
    end
    initial begin #400_000_000; $fatal(1,"bitnet_channels_tb timeout"); end
endmodule
