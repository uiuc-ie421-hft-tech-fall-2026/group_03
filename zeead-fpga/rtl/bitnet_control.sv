`timescale 1ns / 1ps
// Bring-up AXI-Lite control + integer arithmetic, ABI 1. This is not the full
// inference controller. Addresses are relative to a 64 KiB PS aperture.
module bitnet_control #(parameter integer GROUP_HEADS=1, MVM_PORTS=2, SHARED_QUANT=0,
    parameter string MUL_STYLE="dsp" /* ternary multiply mapping: "dsp" KV260, "lut" U55C (see ternary_dot) */,
    // Vector core elements per cycle, U55C only (BITNET_CHANNEL_PORTS); see vector_dma.
    parameter integer VECTOR_LANES=1,
    // Exact two-pass LM head from the int8 slices of the channel images
    // (tools/pack_model.py --int8-head), U55C only (BITNET_CHANNEL_IMAGES); see lm_head_two_pass_lane.
    parameter integer HEAD_INT8=0,
    // Hidden fixed-point width of the int8 head's first pass (24, or 16: smaller, same pruning offline).
    parameter integer HEAD_HB=24,
    // Per-lane matvec weight prefetch FIFO depth in beats, U55C only (BITNET_CHANNEL_PORTS); see matvec_dma.
    parameter integer WEIGHT_PREFETCH=0,
    // AXI-Lite debug dot product at 0x40-0x5c (one ternary_dot, ~29.5k LUT on U55C).
    // 0 drops it, U55C only (BITNET_CHANNEL_PORTS): 0x54 then answers SLVERR, 0x58 reads 0.
    parameter integer REGISTER_DOT=1,
    // Per-channel weight images (tools/pack_model.py --channels): channel i's image
    // at CHANNEL_BASE+i*CHANNEL_STRIDE, read by matvec and LM head lane i. 0 = the
    // contiguous image only. Nonzero needs BITNET_CHANNEL_IMAGES and bitnet_channel_pkg.sv.
    parameter logic [39:0] CHANNEL_BASE=0, CHANNEL_STRIDE=0,
    // Weighted-V dimensions per issue in grouped attention: 4 (shipped) or 8 (see attention_weighted_v).
    parameter integer WEIGHTED_DIMENSIONS=4,
    // 1: grouped-attention QK heads keep the query in distributed RAM (attention_qk_engine).
    parameter integer QK_QUERY_LUTRAM=0,
    // Number of ch_axi masters: MVM_PORTS when it is 8 or more, else one unused stub.
    localparam integer CHANNELS=MVM_PORTS>=8 ? MVM_PORTS : 1) (
    input logic clk,
    input logic resetn,
    input logic [15:0] s_axi_awaddr,
    input logic [2:0] s_axi_awprot,
    input logic s_axi_awvalid,
    output logic s_axi_awready,
    input logic [31:0] s_axi_wdata,
    input logic [3:0] s_axi_wstrb,
    input logic s_axi_wvalid,
    output logic s_axi_wready,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input logic s_axi_bready,
    input logic [15:0] s_axi_araddr,
    input logic [2:0] s_axi_arprot,
    input logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid,
    input logic s_axi_rready,
    output logic irq,
    output logic [39:0] m_axi_araddr,
    output logic [7:0] m_axi_arlen,
    output logic [2:0] m_axi_arsize,
    output logic [1:0] m_axi_arburst,
    output logic [5:0] m_axi_arid,
    output logic [3:0] m_axi_arcache,
    output logic [2:0] m_axi_arprot,
    output logic m_axi_arlock,
    output logic [3:0] m_axi_arqos,
    output logic m_axi_arvalid,
    input logic m_axi_arready,
    input logic [127:0] m_axi_rdata,
    input logic [1:0] m_axi_rresp,
    input logic [5:0] m_axi_rid,
    input logic m_axi_rlast, m_axi_rvalid,
    output logic m_axi_rready,
    output logic [39:0] m_axi_awaddr,
    output logic [7:0] m_axi_awlen,
    output logic [2:0] m_axi_awsize,
    output logic [1:0] m_axi_awburst,
    output logic [5:0] m_axi_awid,
    output logic [3:0] m_axi_awcache,
    output logic [2:0] m_axi_awprot,
    output logic m_axi_awlock,
    output logic [3:0] m_axi_awqos,
    output logic m_axi_awvalid,
    input logic m_axi_awready,
    output logic [127:0] m_axi_wdata,
    output logic [15:0] m_axi_wstrb,
    output logic m_axi_wlast, m_axi_wvalid,
    input logic m_axi_wready,
    input logic [1:0] m_axi_bresp,
    input logic [5:0] m_axi_bid,
    input logic m_axi_bvalid,
    output logic m_axi_bready,
    output logic [39:0] mvm_axi_araddr,
    output logic [7:0] mvm_axi_arlen,
    output logic [2:0] mvm_axi_arsize,
    output logic [1:0] mvm_axi_arburst,
    output logic [5:0] mvm_axi_arid,
    output logic [3:0] mvm_axi_arcache,
    output logic [2:0] mvm_axi_arprot,
    output logic mvm_axi_arlock,
    output logic [3:0] mvm_axi_arqos,
    output logic mvm_axi_arvalid,
    input logic mvm_axi_arready,
    input logic [127:0] mvm_axi_rdata,
    input logic [1:0] mvm_axi_rresp,
    input logic [5:0] mvm_axi_rid,
    input logic mvm_axi_rlast, mvm_axi_rvalid,
    output logic mvm_axi_rready,
    output logic [39:0] mvm_axi_awaddr,
    output logic [7:0] mvm_axi_awlen,
    output logic [2:0] mvm_axi_awsize,
    output logic [1:0] mvm_axi_awburst,
    output logic [5:0] mvm_axi_awid,
    output logic [3:0] mvm_axi_awcache,
    output logic [2:0] mvm_axi_awprot,
    output logic mvm_axi_awlock,
    output logic [3:0] mvm_axi_awqos,
    output logic mvm_axi_awvalid,
    input logic mvm_axi_awready,
    output logic [127:0] mvm_axi_wdata,
    output logic [15:0] mvm_axi_wstrb,
    output logic mvm_axi_wlast, mvm_axi_wvalid,
    input logic mvm_axi_wready,
    input logic [1:0] mvm_axi_bresp,
    input logic [5:0] mvm_axi_bid,
    input logic mvm_axi_bvalid,
    output logic mvm_axi_bready,
    output logic [39:0] vec_axi_araddr,
    output logic [7:0] vec_axi_arlen,
    output logic [2:0] vec_axi_arsize,
    output logic [1:0] vec_axi_arburst,
    output logic [5:0] vec_axi_arid,
    output logic [3:0] vec_axi_arcache,
    output logic [2:0] vec_axi_arprot,
    output logic vec_axi_arlock,
    output logic [3:0] vec_axi_arqos,
    output logic vec_axi_arvalid,
    input logic vec_axi_arready,
    input logic [127:0] vec_axi_rdata,
    input logic [1:0] vec_axi_rresp,
    input logic [5:0] vec_axi_rid,
    input logic vec_axi_rlast, vec_axi_rvalid,
    output logic vec_axi_rready,
    output logic [39:0] vec_axi_awaddr,
    output logic [7:0] vec_axi_awlen,
    output logic [2:0] vec_axi_awsize,
    output logic [1:0] vec_axi_awburst,
    output logic [5:0] vec_axi_awid,
    output logic [3:0] vec_axi_awcache,
    output logic [2:0] vec_axi_awprot,
    output logic vec_axi_awlock,
    output logic [3:0] vec_axi_awqos,
    output logic vec_axi_awvalid,
    input logic vec_axi_awready,
    output logic [127:0] vec_axi_wdata,
    output logic [15:0] vec_axi_wstrb,
    output logic vec_axi_wlast, vec_axi_wvalid,
    input logic vec_axi_wready,
    input logic [1:0] vec_axi_bresp,
    input logic [5:0] vec_axi_bid,
    input logic vec_axi_bvalid,
    output logic vec_axi_bready,
    output logic [39:0] attn_axi_araddr,
    output logic [7:0] attn_axi_arlen,
    output logic [2:0] attn_axi_arsize,
    output logic [1:0] attn_axi_arburst,
    output logic [5:0] attn_axi_arid,
    output logic [3:0] attn_axi_arcache,
    output logic [2:0] attn_axi_arprot,
    output logic attn_axi_arlock,
    output logic [3:0] attn_axi_arqos,
    output logic attn_axi_arvalid,
    input logic attn_axi_arready,
    input logic [127:0] attn_axi_rdata,
    input logic [1:0] attn_axi_rresp,
    input logic [5:0] attn_axi_rid,
    input logic attn_axi_rlast, attn_axi_rvalid,
    output logic attn_axi_rready,
    output logic [39:0] attn_axi_awaddr,
    output logic [7:0] attn_axi_awlen,
    output logic [2:0] attn_axi_awsize,
    output logic [1:0] attn_axi_awburst,
    output logic [5:0] attn_axi_awid,
    output logic [3:0] attn_axi_awcache,
    output logic [2:0] attn_axi_awprot,
    output logic attn_axi_awlock,
    output logic [3:0] attn_axi_awqos,
    output logic attn_axi_awvalid,
    input logic attn_axi_awready,
    output logic [127:0] attn_axi_wdata,
    output logic [15:0] attn_axi_wstrb,
    output logic attn_axi_wlast, attn_axi_wvalid,
    input logic attn_axi_wready,
    input logic [1:0] attn_axi_bresp,
    input logic [5:0] attn_axi_bid,
    input logic attn_axi_bvalid,
    output logic attn_axi_bready
`ifdef BITNET_CHANNEL_PORTS
    ,
    // Per-channel masters, one per HBM pseudo-channel. Used only when MVM_PORTS>=8:
    // channel p carries LM head lane p while the head is busy, else matvec lane p.
    // With MVM_PORTS 2 or 4 there is one stub channel, tied to zero.
    output logic [39:0] ch_axi_araddr [CHANNELS],
    output logic [7:0] ch_axi_arlen [CHANNELS],
    output logic [2:0] ch_axi_arsize [CHANNELS],
    output logic [1:0] ch_axi_arburst [CHANNELS],
    output logic [5:0] ch_axi_arid [CHANNELS],
    output logic [3:0] ch_axi_arcache [CHANNELS],
    output logic [2:0] ch_axi_arprot [CHANNELS],
    output logic ch_axi_arlock [CHANNELS],
    output logic [3:0] ch_axi_arqos [CHANNELS],
    output logic ch_axi_arvalid [CHANNELS],
    output logic ch_axi_rready [CHANNELS],
    output logic [39:0] ch_axi_awaddr [CHANNELS],
    output logic [7:0] ch_axi_awlen [CHANNELS],
    output logic [2:0] ch_axi_awsize [CHANNELS],
    output logic [1:0] ch_axi_awburst [CHANNELS],
    output logic [5:0] ch_axi_awid [CHANNELS],
    output logic [3:0] ch_axi_awcache [CHANNELS],
    output logic [2:0] ch_axi_awprot [CHANNELS],
    output logic ch_axi_awlock [CHANNELS],
    output logic [3:0] ch_axi_awqos [CHANNELS],
    output logic ch_axi_awvalid [CHANNELS],
    output logic [127:0] ch_axi_wdata [CHANNELS],
    output logic [15:0] ch_axi_wstrb [CHANNELS],
    output logic ch_axi_wlast [CHANNELS],
    output logic ch_axi_wvalid [CHANNELS],
    output logic ch_axi_bready [CHANNELS],
    input logic ch_axi_arready [CHANNELS],
    input logic ch_axi_rvalid [CHANNELS],
    input logic ch_axi_awready [CHANNELS],
    input logic ch_axi_wready [CHANNELS],
    input logic ch_axi_bvalid [CHANNELS],
    input logic [127:0] ch_axi_rdata [CHANNELS],
    input logic [1:0] ch_axi_rresp [CHANNELS],
    input logic [5:0] ch_axi_rid [CHANNELS],
    input logic ch_axi_rlast [CHANNELS],
    input logic [1:0] ch_axi_bresp [CHANNELS],
    input logic [5:0] ch_axi_bid [CHANNELS]
);
`else
);
    // No channel ports in this build: the ch_axi signals are internal and unused.
    logic [39:0] ch_axi_araddr [CHANNELS];
    logic [7:0] ch_axi_arlen [CHANNELS];
    logic [2:0] ch_axi_arsize [CHANNELS];
    logic [1:0] ch_axi_arburst [CHANNELS];
    logic [5:0] ch_axi_arid [CHANNELS];
    logic [3:0] ch_axi_arcache [CHANNELS];
    logic [2:0] ch_axi_arprot [CHANNELS];
    logic ch_axi_arlock [CHANNELS];
    logic [3:0] ch_axi_arqos [CHANNELS];
    logic ch_axi_arvalid [CHANNELS];
    logic ch_axi_rready [CHANNELS];
    logic [39:0] ch_axi_awaddr [CHANNELS];
    logic [7:0] ch_axi_awlen [CHANNELS];
    logic [2:0] ch_axi_awsize [CHANNELS];
    logic [1:0] ch_axi_awburst [CHANNELS];
    logic [5:0] ch_axi_awid [CHANNELS];
    logic [3:0] ch_axi_awcache [CHANNELS];
    logic [2:0] ch_axi_awprot [CHANNELS];
    logic ch_axi_awlock [CHANNELS];
    logic [3:0] ch_axi_awqos [CHANNELS];
    logic ch_axi_awvalid [CHANNELS];
    logic [127:0] ch_axi_wdata [CHANNELS];
    logic [15:0] ch_axi_wstrb [CHANNELS];
    logic ch_axi_wlast [CHANNELS];
    logic ch_axi_wvalid [CHANNELS];
    logic ch_axi_bready [CHANNELS];
    logic ch_axi_arready [CHANNELS];
    logic ch_axi_rvalid [CHANNELS];
    logic ch_axi_awready [CHANNELS];
    logic ch_axi_wready [CHANNELS];
    logic ch_axi_bvalid [CHANNELS];
    logic [127:0] ch_axi_rdata [CHANNELS];
    logic [1:0] ch_axi_rresp [CHANNELS];
    logic [5:0] ch_axi_rid [CHANNELS];
    logic ch_axi_rlast [CHANNELS];
    logic [1:0] ch_axi_bresp [CHANNELS];
    logic [5:0] ch_axi_bid [CHANNELS];
    initial if(MVM_PORTS>=8) $fatal(1,"MVM_PORTS>=8 needs the ch_axi ports: compile with BITNET_CHANNEL_PORTS defined");
`endif
`ifdef BITNET_CHANNEL_IMAGES
    localparam logic [39:0] HEAD_CHANNEL_TABLE=CHANNEL_BASE+40'(bitnet_channel_pkg::CH_EMBEDDING_OFFSET);
    localparam integer HEAD_CHANNEL_ROWS=bitnet_channel_pkg::CH_EMBEDDING_ROWS;
    localparam logic [39:0] HEAD_INT8_TABLE=HEAD_INT8!=0 && CHANNEL_STRIDE!=0 ?
        CHANNEL_BASE+40'(bitnet_channel_pkg::CH_EMBEDDING_INT8_OFFSET) : 40'd0;
    initial if(HEAD_INT8!=0 && CHANNEL_STRIDE==0) $fatal(1,"HEAD_INT8 needs per-channel images (CHANNEL_STRIDE)");
    // The images split rows for exactly CHANNEL_LANES lanes, and each must fit its stride.
    initial if(CHANNEL_STRIDE!=0 && (MVM_PORTS!=bitnet_channel_pkg::CHANNEL_LANES ||
                                     CHANNEL_STRIDE<bitnet_channel_pkg::CHANNEL_IMAGE_BYTES))
        $fatal(1,"Per-channel images were packed for %0d lanes of %0d bytes",
               bitnet_channel_pkg::CHANNEL_LANES,bitnet_channel_pkg::CHANNEL_IMAGE_BYTES);
`else
    localparam logic [39:0] HEAD_CHANNEL_TABLE=0;
    localparam integer HEAD_CHANNEL_ROWS=0;
    initial if(CHANNEL_STRIDE!=0) $fatal(1,"Per-channel weights need BITNET_CHANNEL_IMAGES and bitnet_channel_pkg");
`endif
    logic aw_pending, w_pending;
    logic [15:0] awaddr;
    logic [31:0] wdata;
    logic [3:0] wstrb;
    logic [31:0] scratch, ticks, weights;
    logic [127:0] activations;
    logic [9:0] irq_enable;
    logic software_irq, read_pop;
    logic dot_in_valid, dot_in_ready, dot_out_valid, dot_out_ready, dot_error;
    logic signed [31:0] dot_sum;
    wire write_execute = aw_pending && w_pending && !s_axi_bvalid;
    // Layer command owns all DMA engines from acceptance through completion.
    logic [39:0] layer_x_addr,layer_y_addr,layer_workspace_addr;
    logic [31:0] layer_index,layer_position;
    logic  lc_cmd_ready;
    logic lc_busy,lc_direct_busy;
    logic dc_ready,dc_busy,dc_done,dc_faulted,dc_stage_done;
    logic [5:0] dc_errors,dc_layer_errors,dc_active_stage,dc_completed_layers;
    logic [1:0] dc_embedding_errors;
    logic [6:0] dc_norm_errors;
    logic [12:0] dc_valid_tokens;
    logic [31:0] dc_cycles,decoder_token,decoder_position;
    logic [39:0] dc_result_addr;
    wire decoder_request,decoder_accept,decoder_ack;
    assign lc_busy=dc_busy || lc_direct_busy;
    logic hc_ready,hc_busy,hc_done;
    logic mvm_busy,vec_busy,attn_busy;
    wire wide_mvm=MVM_PORTS==4 && mvm_busy;
    // MVM_PORTS selects the port mapping. 2 or 4: the KV260 mapping onto the four
    // named masters (kv260_ports below). 8 to 32: one ch_axi master per matvec
    // lane and LM head lane (channel_ports below).
    localparam bit WIDE=MVM_PORTS>=8;
    localparam integer AXI_LANES=WIDE ? MVM_PORTS : 4;
    initial if(MVM_PORTS!=2 && MVM_PORTS!=4 && (MVM_PORTS<8 || MVM_PORTS>32))
        $fatal(1,"MVM_PORTS must be 2 or 4 (KV260 ports) or 8 to 32 (per-channel ports)");
    logic [3:0] hc_errors;
    logic [2:0] hc_engine_errors;
    logic [39:0] head_hidden_addr,head_logits_addr;
    logic [31:0] head_first_row,head_rows,hc_token,hc_rows,hc_cycles,hc_read_beats,hc_write_beats;
    logic [15:0] hc_logit;
    wire head_request,head_available,head_accept,head_ack;
    wire layer_request,layer_available,layer_accept,layer_ack;
    logic gc_ready,gc_busy,gc_done,gc_faulted,gc_append_ready,gc_output_valid,gc_pop_pending;
    logic [3:0] gc_errors;
    logic [2:0] gc_stop;
    logic [12:0] gc_append,gc_process,gc_prompt,gc_generated;
    logic [31:0] gc_limit,gc_cycles,gc_output_token;
    logic gc_dec_cmd,gc_dec_clear,gc_dec_ack,gc_head_cmd,gc_head_ack;
    logic [31:0] gc_dec_token;
    logic [12:0] gc_dec_position;
    logic [39:0] gc_hidden_addr;
    wire gc_request,gc_available,gc_accept,gc_ack,gc_append_request,gc_append_available;
    // Passive physical-port accounting for one autonomous generation command.
    // This observes payload handshakes; it never changes AXI flow control.
    logic [31:0] bw_cycles;
    logic bw_overflow,bw_invalid;
    // Monitored ports. KV260 mapping: the four HP ports, m_axi first. Per-channel
    // mapping: every channel, then vec_axi, then attn_axi.
    localparam integer BW_PORTS=MVM_PORTS>=8 ? MVM_PORTS+2 : 4;
    logic [BW_PORTS-1:0] bw_arvalid,bw_arready,bw_rvalid,bw_rready,bw_rlast,bw_wvalid,bw_wready;
    logic [31:0] bw_reads[BW_PORTS],bw_writes[BW_PORTS],bw_backpressure[BW_PORTS],bw_wait[BW_PORTS],bw_arstall[BW_PORTS];
`ifdef BITNET_CHANNEL_PORTS
    // Pending bandwidth-counter read (see bw_legacy below).
    logic bw_pending;
    logic [$clog2(BW_PORTS)-1:0] bw_sel_port;
    logic [2:0] bw_sel_idx;
`endif
    axi_bandwidth_monitor #(.PORTS(BW_PORTS)) bandwidth (
        .clk(clk),.resetn(resetn),.start(gc_accept),.active(gc_busy),
        .arvalid(bw_arvalid),
        .arready(bw_arready),
        .rvalid(bw_rvalid),
        .rready(bw_rready),
        .rlast(bw_rlast),
        .wvalid(bw_wvalid),
        .wready(bw_wready),
        .cycles(bw_cycles),.overflow(bw_overflow),.invalid(bw_invalid),
        .read_beats(bw_reads),.write_beats(bw_writes),
        .read_backpressure(bw_backpressure),.memory_wait(bw_wait),.ar_stall(bw_arstall)
    );

    wire gc_owned=gc_busy || gc_append!=0 || gc_faulted;
    wire parent_busy=lc_busy || hc_busy || gc_owned;
    logic [39:0] hc_axi_araddr[AXI_LANES];
    logic [39:0] dd_axi_araddr,mv_axi_araddr[AXI_LANES];
    logic [7:0] hc_axi_arlen[AXI_LANES];
    logic [7:0] dd_axi_arlen,mv_axi_arlen[AXI_LANES];
    logic [2:0] hc_axi_arsize[AXI_LANES];
    logic [2:0] dd_axi_arsize,mv_axi_arsize[AXI_LANES];
    logic [1:0] hc_axi_arburst[AXI_LANES];
    logic [1:0] dd_axi_arburst,mv_axi_arburst[AXI_LANES];
    logic [5:0] hc_axi_arid[AXI_LANES];
    logic [5:0] dd_axi_arid,mv_axi_arid[AXI_LANES];
    logic [3:0] hc_axi_arcache[AXI_LANES];
    logic [3:0] dd_axi_arcache,mv_axi_arcache[AXI_LANES];
    logic [2:0] hc_axi_arprot[AXI_LANES];
    logic [2:0] dd_axi_arprot,mv_axi_arprot[AXI_LANES];
    logic  hc_axi_arlock[AXI_LANES];
    logic  dd_axi_arlock,mv_axi_arlock[AXI_LANES];
    logic [3:0] hc_axi_arqos[AXI_LANES];
    logic [3:0] dd_axi_arqos,mv_axi_arqos[AXI_LANES];
    logic  hc_axi_arvalid[AXI_LANES];
    logic  dd_axi_arvalid,mv_axi_arvalid[AXI_LANES];
    logic  hc_axi_arready[AXI_LANES];
    logic [127:0] hc_axi_rdata[AXI_LANES];
    logic [1:0] hc_axi_rresp[AXI_LANES];
    logic [5:0] hc_axi_rid[AXI_LANES];
    logic  hc_axi_rlast[AXI_LANES];
    logic  hc_axi_rvalid[AXI_LANES];
    logic  hc_axi_rready[AXI_LANES];
    logic  dd_axi_rready,mv_axi_rready[AXI_LANES];
    logic [39:0] hc_axi_awaddr[AXI_LANES];
    logic [39:0] dd_axi_awaddr,mv_axi_awaddr[AXI_LANES];
    logic [7:0] hc_axi_awlen[AXI_LANES];
    logic [7:0] dd_axi_awlen,mv_axi_awlen[AXI_LANES];
    logic [2:0] hc_axi_awsize[AXI_LANES];
    logic [2:0] dd_axi_awsize,mv_axi_awsize[AXI_LANES];
    logic [1:0] hc_axi_awburst[AXI_LANES];
    logic [1:0] dd_axi_awburst,mv_axi_awburst[AXI_LANES];
    logic [5:0] hc_axi_awid[AXI_LANES];
    logic [5:0] dd_axi_awid,mv_axi_awid[AXI_LANES];
    logic [3:0] hc_axi_awcache[AXI_LANES];
    logic [3:0] dd_axi_awcache,mv_axi_awcache[AXI_LANES];
    logic [2:0] hc_axi_awprot[AXI_LANES];
    logic [2:0] dd_axi_awprot,mv_axi_awprot[AXI_LANES];
    logic  hc_axi_awlock[AXI_LANES];
    logic  dd_axi_awlock,mv_axi_awlock[AXI_LANES];
    logic [3:0] hc_axi_awqos[AXI_LANES];
    logic [3:0] dd_axi_awqos,mv_axi_awqos[AXI_LANES];
    logic  hc_axi_awvalid[AXI_LANES];
    logic  dd_axi_awvalid,mv_axi_awvalid[AXI_LANES];
    logic  hc_axi_awready[AXI_LANES];
    logic [127:0] hc_axi_wdata[AXI_LANES];
    logic [127:0] dd_axi_wdata,mv_axi_wdata[AXI_LANES];
    logic [15:0] hc_axi_wstrb[AXI_LANES];
    logic [15:0] dd_axi_wstrb,mv_axi_wstrb[AXI_LANES];
    logic  hc_axi_wlast[AXI_LANES];
    logic  dd_axi_wlast,mv_axi_wlast[AXI_LANES];
    logic  hc_axi_wvalid[AXI_LANES];
    logic  dd_axi_wvalid,mv_axi_wvalid[AXI_LANES];
    logic  hc_axi_wready[AXI_LANES];
    logic [1:0] hc_axi_bresp[AXI_LANES];
    logic [5:0] hc_axi_bid[AXI_LANES];
    logic  hc_axi_bvalid[AXI_LANES];
    logic  hc_axi_bready[AXI_LANES];
    logic  dd_axi_bready,mv_axi_bready[AXI_LANES];
    logic mv_axi_arready[AXI_LANES];
    logic [127:0] mv_axi_rdata[AXI_LANES];
    logic [1:0] mv_axi_rresp[AXI_LANES];
    logic [5:0] mv_axi_rid[AXI_LANES];
    logic mv_axi_rlast[AXI_LANES];
    logic mv_axi_rvalid[AXI_LANES];
    logic mv_axi_awready[AXI_LANES];
    logic mv_axi_wready[AXI_LANES];
    logic [1:0] mv_axi_bresp[AXI_LANES];
    logic [5:0] mv_axi_bid[AXI_LANES];
    logic mv_axi_bvalid[AXI_LANES];
`ifdef BITNET_CHANNEL_IMAGES
    lm_head_parallel_dma #(.PORTS(AXI_LANES),.CHANNEL_TABLE(HEAD_CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(HEAD_CHANNEL_ROWS),
                           .INT8_TABLE(HEAD_INT8_TABLE),.HB(HEAD_HB)) head_dma (
`else
    lm_head_parallel_dma #(.PORTS(AXI_LANES),.CHANNEL_TABLE(HEAD_CHANNEL_TABLE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.CHANNEL_ROWS(HEAD_CHANNEL_ROWS)) head_dma (
`endif
        .clk(clk),.resetn(resetn),.cmd_valid(gc_busy ? gc_head_cmd : head_accept),.cmd_ready(hc_ready),
        .cmd_hidden_addr(gc_busy ? gc_hidden_addr : head_hidden_addr),.cmd_logits_addr(head_logits_addr),
        .cmd_first_row(gc_busy ? 32'd0 : head_first_row),.cmd_rows(gc_busy ? 32'd128256 : head_rows),.cmd_capture(!gc_busy && wdata[1]),
        .ack(gc_busy ? gc_head_ack : ((head_ack && !lc_busy && !gc_owned) || layer_accept || decoder_accept || gc_accept)),.busy(hc_busy),.done(hc_done),
        .errors(hc_errors),.engine_errors(hc_engine_errors),.selected_token(hc_token),.selected_logit(hc_logit),
        .completed_rows(hc_rows),.cycles(hc_cycles),.read_beats(hc_read_beats),.write_beats(hc_write_beats),
        .m_axi_araddr(hc_axi_araddr),
        .m_axi_arlen(hc_axi_arlen),
        .m_axi_arsize(hc_axi_arsize),
        .m_axi_arburst(hc_axi_arburst),
        .m_axi_arid(hc_axi_arid),
        .m_axi_arcache(hc_axi_arcache),
        .m_axi_arprot(hc_axi_arprot),
        .m_axi_arlock(hc_axi_arlock),
        .m_axi_arqos(hc_axi_arqos),
        .m_axi_arvalid(hc_axi_arvalid),
        .m_axi_arready(hc_axi_arready),
        .m_axi_rdata(hc_axi_rdata),
        .m_axi_rresp(hc_axi_rresp),
        .m_axi_rid(hc_axi_rid),
        .m_axi_rlast(hc_axi_rlast),
        .m_axi_rvalid(hc_axi_rvalid),
        .m_axi_rready(hc_axi_rready),
        .m_axi_awaddr(hc_axi_awaddr),
        .m_axi_awlen(hc_axi_awlen),
        .m_axi_awsize(hc_axi_awsize),
        .m_axi_awburst(hc_axi_awburst),
        .m_axi_awid(hc_axi_awid),
        .m_axi_awcache(hc_axi_awcache),
        .m_axi_awprot(hc_axi_awprot),
        .m_axi_awlock(hc_axi_awlock),
        .m_axi_awqos(hc_axi_awqos),
        .m_axi_awvalid(hc_axi_awvalid),
        .m_axi_awready(hc_axi_awready),
        .m_axi_wdata(hc_axi_wdata),
        .m_axi_wstrb(hc_axi_wstrb),
        .m_axi_wlast(hc_axi_wlast),
        .m_axi_wvalid(hc_axi_wvalid),
        .m_axi_wready(hc_axi_wready),
        .m_axi_bresp(hc_axi_bresp),
        .m_axi_bid(hc_axi_bid),
        .m_axi_bvalid(hc_axi_bvalid),
        .m_axi_bready(hc_axi_bready)
    );
    logic  lc_done;
    logic  lc_faulted;
    logic [5:0] lc_errors;
    logic [6:0] lc_vector_errors;
    logic [8:0] lc_matvec_errors;
    logic [3:0] lc_multihead_errors;
    logic [2:0] lc_cache_errors;
    logic [6:0] lc_copy_errors;
    logic [5:0] lc_attention_errors;
    logic [4:0] lc_active_stage;
    logic [4:0] lc_completed_stages;
    logic  lc_stage_done;
    logic [31:0] lc_cycles;
    logic  lc_vec_cmd_valid;
    logic [2:0] lc_vec_op;
    logic [15:0] lc_vec_length;
    logic [15:0] lc_vec_position;
    logic [31:0] lc_vec_epsilon;
    logic [39:0] lc_vec_a_addr;
    logic [39:0] lc_vec_b_addr;
    logic [39:0] lc_vec_y_addr;
    logic  lc_vec_ack;
    logic  lc_mv_cmd_valid;
    logic [39:0] lc_mv_activation_addr;
    logic [39:0] lc_mv_weight_addr;
    logic [39:0] lc_mv_result_addr;
    logic [39:0] lc_mv_scale_addr;
    logic [15:0] lc_mv_cols;
    logic [15:0] lc_mv_rows;
    logic [15:0] lc_mv_weight_scale;
    logic  lc_mv_int16;
    logic  lc_mv_bf16_input;
    logic  lc_mv_bf16_output;
    logic  lc_mv_scale_from_ddr;
    logic signed [8:0] lc_mv_shift;
    logic  lc_mv_ack;
    logic  lc_attn_cmd_valid;
    logic [39:0] lc_attn_q_addr;
    logic [39:0] lc_attn_k_addr;
    logic [39:0] lc_attn_v_addr;
    logic [39:0] lc_attn_y_addr;
    logic [12:0] lc_attn_tokens;
    logic [12:0] lc_attn_position;
    logic  lc_attn_ack;
    logic [39:0] ddr_addr;
    logic [31:0] ddr_bytes, ddr_seed;
    logic ddr_ready, ddr_busy, ddr_done;

    logic [2:0] ddr_errors;
    logic [31:0] ddr_cycles, ddr_beats, ddr_as, ddr_ds, ddr_wait, ddr_mismatches, ddr_checksum;
    wire ddr_start = write_execute && awaddr == 16'h0100 && wstrb[0];
    wire ddr_ack = write_execute && awaddr == 16'h0130 && wstrb[0] && wdata[0];
    ddr_test_engine ddr (
        .clk(clk), .resetn(resetn), .cmd_valid(ddr_start && !parent_busy && !mvm_busy), .cmd_ready(ddr_ready),
        .cmd_op(wdata[1:0]), .cmd_addr(ddr_addr), .cmd_bytes(ddr_bytes), .cmd_seed(ddr_seed),
        .ack((ddr_ack && !parent_busy) || (layer_accept || decoder_accept || head_accept || gc_accept)), .busy(ddr_busy), .done(ddr_done), .errors(ddr_errors),
        .cycles(ddr_cycles), .beats(ddr_beats), .address_stalls(ddr_as), .data_stalls(ddr_ds),
        .memory_wait(ddr_wait), .mismatches(ddr_mismatches), .checksum(ddr_checksum),
        .m_axi_araddr(dd_axi_araddr),
        .m_axi_arlen(dd_axi_arlen),
        .m_axi_arsize(dd_axi_arsize),
        .m_axi_arburst(dd_axi_arburst),
        .m_axi_arid(dd_axi_arid),
        .m_axi_arcache(dd_axi_arcache),
        .m_axi_arprot(dd_axi_arprot),
        .m_axi_arlock(dd_axi_arlock),
        .m_axi_arqos(dd_axi_arqos),
        .m_axi_arvalid(dd_axi_arvalid),
        .m_axi_arready((m_axi_arready && !hc_busy && !mvm_busy)),
        .m_axi_rdata(m_axi_rdata),
        .m_axi_rresp(m_axi_rresp),
        .m_axi_rid(m_axi_rid),
        .m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid((m_axi_rvalid && !hc_busy && !mvm_busy)),
        .m_axi_rready(dd_axi_rready),
        .m_axi_awaddr(dd_axi_awaddr),
        .m_axi_awlen(dd_axi_awlen),
        .m_axi_awsize(dd_axi_awsize),
        .m_axi_awburst(dd_axi_awburst),
        .m_axi_awid(dd_axi_awid),
        .m_axi_awcache(dd_axi_awcache),
        .m_axi_awprot(dd_axi_awprot),
        .m_axi_awlock(dd_axi_awlock),
        .m_axi_awqos(dd_axi_awqos),
        .m_axi_awvalid(dd_axi_awvalid),
        .m_axi_awready((m_axi_awready && !hc_busy && !mvm_busy)),
        .m_axi_wdata(dd_axi_wdata),
        .m_axi_wstrb(dd_axi_wstrb),
        .m_axi_wlast(dd_axi_wlast),
        .m_axi_wvalid(dd_axi_wvalid),
        .m_axi_wready((m_axi_wready && !hc_busy && !mvm_busy)),
        .m_axi_bresp(m_axi_bresp),
        .m_axi_bid(m_axi_bid),
        .m_axi_bvalid((m_axi_bvalid && !hc_busy && !mvm_busy)),
        .m_axi_bready(dd_axi_bready)
    );


    logic [39:0] mvm_activation_addr, mvm_weight_addr, mvm_result_addr;
    logic [31:0] mvm_dimensions;
    logic mvm_int16;
    logic mvm_bf16_output;
    logic mvm_bf16_input;
    logic [31:0] mvm_scaling;
    logic mvm_ready, mvm_done;
    logic [8:0] mvm_errors;
    logic [31:0] mvm_cycles, mvm_read_beats, mvm_write_beats, mvm_read_wait, mvm_compute_stalls;
    wire mvm_start = write_execute && awaddr == 16'h0200 && wstrb[0] && wdata[0];
    wire mvm_ack = write_execute && awaddr == 16'h0238 && wstrb[0] && wdata[0];
`ifdef BITNET_CHANNEL_PORTS
    matvec_parallel_dma #(.RADIX3(bitnet_model_pkg::MODEL_ABI==2),.PORTS(MVM_PORTS),.SHARED_QUANT(SHARED_QUANT),.MUL_STYLE(MUL_STYLE),
                          .CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE),.WEIGHT_PREFETCH(WEIGHT_PREFETCH)) mvm (
`else
    matvec_parallel_dma #(.RADIX3(bitnet_model_pkg::MODEL_ABI==2),.PORTS(MVM_PORTS),.SHARED_QUANT(SHARED_QUANT),.MUL_STYLE(MUL_STYLE),
                          .CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE)) mvm (
`endif
        .clk(clk), .resetn(resetn), .cmd_valid(lc_busy ? lc_mv_cmd_valid : (mvm_start && !hc_busy && !gc_owned && !ddr_busy && (MVM_PORTS!=4 || (!vec_busy && !attn_busy)))), .cmd_ready(mvm_ready),
        .cmd_activation_addr(lc_busy ? lc_mv_activation_addr : mvm_activation_addr), .cmd_weight_addr(lc_busy ? lc_mv_weight_addr : mvm_weight_addr), .cmd_result_addr(lc_busy ? lc_mv_result_addr : mvm_result_addr),
        .cmd_cols(lc_busy ? lc_mv_cols : mvm_dimensions[15:0]), .cmd_rows(lc_busy ? lc_mv_rows : mvm_dimensions[31:16]),
        .cmd_int16(lc_busy ? lc_mv_int16 : mvm_int16),
        .cmd_bf16_output(lc_busy ? lc_mv_bf16_output : mvm_bf16_output), .cmd_shift(lc_busy ? lc_mv_shift : mvm_scaling[8:0]), .cmd_weight_scale(lc_busy ? lc_mv_weight_scale : mvm_scaling[31:16]),
        .cmd_scale_from_ddr(lc_busy && lc_mv_scale_from_ddr), .cmd_scale_addr(lc_mv_scale_addr),
        .cmd_bf16_input(lc_busy ? lc_mv_bf16_input : mvm_bf16_input),
        .ack(lc_busy ? lc_mv_ack : ((mvm_ack && !hc_busy && !gc_owned) || (layer_accept || decoder_accept || head_accept || gc_accept))), .busy(mvm_busy), .done(mvm_done), .errors(mvm_errors),
        .cycles(mvm_cycles), .read_beats(mvm_read_beats), .write_beats(mvm_write_beats),
        .read_wait(mvm_read_wait), .compute_stalls(mvm_compute_stalls),
        .m_axi_araddr(mv_axi_araddr[0:MVM_PORTS-1]),
        .m_axi_arlen(mv_axi_arlen[0:MVM_PORTS-1]),
        .m_axi_arsize(mv_axi_arsize[0:MVM_PORTS-1]),
        .m_axi_arburst(mv_axi_arburst[0:MVM_PORTS-1]),
        .m_axi_arid(mv_axi_arid[0:MVM_PORTS-1]),
        .m_axi_arcache(mv_axi_arcache[0:MVM_PORTS-1]),
        .m_axi_arprot(mv_axi_arprot[0:MVM_PORTS-1]),
        .m_axi_arlock(mv_axi_arlock[0:MVM_PORTS-1]),
        .m_axi_arqos(mv_axi_arqos[0:MVM_PORTS-1]),
        .m_axi_arvalid(mv_axi_arvalid[0:MVM_PORTS-1]),
        .m_axi_arready(mv_axi_arready[0:MVM_PORTS-1]),
        .m_axi_rdata(mv_axi_rdata[0:MVM_PORTS-1]),
        .m_axi_rresp(mv_axi_rresp[0:MVM_PORTS-1]),
        .m_axi_rid(mv_axi_rid[0:MVM_PORTS-1]),
        .m_axi_rlast(mv_axi_rlast[0:MVM_PORTS-1]),
        .m_axi_rvalid(mv_axi_rvalid[0:MVM_PORTS-1]),
        .m_axi_rready(mv_axi_rready[0:MVM_PORTS-1]),
        .m_axi_awaddr(mv_axi_awaddr[0:MVM_PORTS-1]),
        .m_axi_awlen(mv_axi_awlen[0:MVM_PORTS-1]),
        .m_axi_awsize(mv_axi_awsize[0:MVM_PORTS-1]),
        .m_axi_awburst(mv_axi_awburst[0:MVM_PORTS-1]),
        .m_axi_awid(mv_axi_awid[0:MVM_PORTS-1]),
        .m_axi_awcache(mv_axi_awcache[0:MVM_PORTS-1]),
        .m_axi_awprot(mv_axi_awprot[0:MVM_PORTS-1]),
        .m_axi_awlock(mv_axi_awlock[0:MVM_PORTS-1]),
        .m_axi_awqos(mv_axi_awqos[0:MVM_PORTS-1]),
        .m_axi_awvalid(mv_axi_awvalid[0:MVM_PORTS-1]),
        .m_axi_awready(mv_axi_awready[0:MVM_PORTS-1]),
        .m_axi_wdata(mv_axi_wdata[0:MVM_PORTS-1]),
        .m_axi_wstrb(mv_axi_wstrb[0:MVM_PORTS-1]),
        .m_axi_wlast(mv_axi_wlast[0:MVM_PORTS-1]),
        .m_axi_wvalid(mv_axi_wvalid[0:MVM_PORTS-1]),
        .m_axi_wready(mv_axi_wready[0:MVM_PORTS-1]),
        .m_axi_bresp(mv_axi_bresp[0:MVM_PORTS-1]),
        .m_axi_bid(mv_axi_bid[0:MVM_PORTS-1]),
        .m_axi_bvalid(mv_axi_bvalid[0:MVM_PORTS-1]),
        .m_axi_bready(mv_axi_bready[0:MVM_PORTS-1])
    );

    logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr;
    logic [31:0] attn_tokens,attn_position;
    logic attn_ready,attn_done;
    logic [5:0] attn_errors;
    logic [31:0] attn_cycles,attn_read_beats,attn_write_beats,attn_read_wait;
    wire attn_start=write_execute && awaddr==16'h0400 && wstrb[0] && wdata[0];
    wire attn_ack=write_execute && awaddr==16'h0440 && wstrb[0] && wdata[0];
    // HP3 goes to the head while hc_busy, then to a wide projection or attention.
    logic [39:0] ae_axi_araddr;
    logic [7:0] ae_axi_arlen;
    logic [2:0] ae_axi_arsize;
    logic [1:0] ae_axi_arburst;
    logic [5:0] ae_axi_arid;
    logic [3:0] ae_axi_arcache;
    logic [2:0] ae_axi_arprot;
    logic ae_axi_arlock;
    logic [3:0] ae_axi_arqos;
    logic ae_axi_arvalid;
    logic ae_axi_rready;
    logic [39:0] ae_axi_awaddr;
    logic [7:0] ae_axi_awlen;
    logic [2:0] ae_axi_awsize;
    logic [1:0] ae_axi_awburst;
    logic [5:0] ae_axi_awid;
    logic [3:0] ae_axi_awcache;
    logic [2:0] ae_axi_awprot;
    logic ae_axi_awlock;
    logic [3:0] ae_axi_awqos;
    logic ae_axi_awvalid;
    logic [127:0] ae_axi_wdata;
    logic [15:0] ae_axi_wstrb;
    logic ae_axi_wlast;
    logic ae_axi_wvalid;
    logic ae_axi_bready;
    logic ae_axi_arready;
    logic [127:0] ae_axi_rdata;
    logic [1:0] ae_axi_rresp;
    logic [5:0] ae_axi_rid;
    logic ae_axi_rlast;
    logic ae_axi_rvalid;
    logic ae_axi_awready;
    logic ae_axi_wready;
    logic [1:0] ae_axi_bresp;
    logic [5:0] ae_axi_bid;
    logic ae_axi_bvalid;
    for(genvar p=MVM_PORTS;p<4;p++) begin : unused_projection_ports
        assign mv_axi_araddr[p]='0;
        assign mv_axi_arlen[p]='0;
        assign mv_axi_arsize[p]='0;
        assign mv_axi_arburst[p]='0;
        assign mv_axi_arid[p]='0;
        assign mv_axi_arcache[p]='0;
        assign mv_axi_arprot[p]='0;
        assign mv_axi_arlock[p]='0;
        assign mv_axi_arqos[p]='0;
        assign mv_axi_arvalid[p]='0;
        assign mv_axi_rready[p]='0;
        assign mv_axi_awaddr[p]='0;
        assign mv_axi_awlen[p]='0;
        assign mv_axi_awsize[p]='0;
        assign mv_axi_awburst[p]='0;
        assign mv_axi_awid[p]='0;
        assign mv_axi_awcache[p]='0;
        assign mv_axi_awprot[p]='0;
        assign mv_axi_awlock[p]='0;
        assign mv_axi_awqos[p]='0;
        assign mv_axi_awvalid[p]='0;
        assign mv_axi_wdata[p]='0;
        assign mv_axi_wstrb[p]='0;
        assign mv_axi_wlast[p]='0;
        assign mv_axi_wvalid[p]='0;
        assign mv_axi_bready[p]='0;
    end
    if(GROUP_HEADS==1) begin: single_attention
    attention_dma attention (
        .clk(clk),.resetn(resetn),.cmd_valid(lc_busy ? lc_attn_cmd_valid : (attn_start && !hc_busy && !gc_owned && !wide_mvm)),.cmd_ready(attn_ready),
        .cmd_tokens(lc_busy ? lc_attn_tokens : attn_tokens[12:0]),.cmd_position(lc_busy ? lc_attn_position : attn_position[12:0]),
        .cmd_q_addr(lc_busy ? lc_attn_q_addr : attn_q_addr),.cmd_k_addr(lc_busy ? lc_attn_k_addr : attn_k_addr),.cmd_v_addr(lc_busy ? lc_attn_v_addr : attn_v_addr),.cmd_y_addr(lc_busy ? lc_attn_y_addr : attn_y_addr),
        .ack(lc_busy ? lc_attn_ack : ((attn_ack && !hc_busy && !gc_owned) || (layer_accept || decoder_accept || head_accept || gc_accept))),.busy(attn_busy),.done(attn_done),.errors(attn_errors),
        .cycles(attn_cycles),.read_beats(attn_read_beats),.write_beats(attn_write_beats),.read_wait(attn_read_wait),
        .m_axi_araddr(ae_axi_araddr),
        .m_axi_arlen(ae_axi_arlen),
        .m_axi_arsize(ae_axi_arsize),
        .m_axi_arburst(ae_axi_arburst),
        .m_axi_arid(ae_axi_arid),
        .m_axi_arcache(ae_axi_arcache),
        .m_axi_arprot(ae_axi_arprot),
        .m_axi_arlock(ae_axi_arlock),
        .m_axi_arqos(ae_axi_arqos),
        .m_axi_arvalid(ae_axi_arvalid),
        .m_axi_arready(ae_axi_arready),
        .m_axi_rdata(ae_axi_rdata),
        .m_axi_rresp(ae_axi_rresp),
        .m_axi_rid(ae_axi_rid),
        .m_axi_rlast(ae_axi_rlast),
        .m_axi_rvalid(ae_axi_rvalid),
        .m_axi_rready(ae_axi_rready),
        .m_axi_awaddr(ae_axi_awaddr),
        .m_axi_awlen(ae_axi_awlen),
        .m_axi_awsize(ae_axi_awsize),
        .m_axi_awburst(ae_axi_awburst),
        .m_axi_awid(ae_axi_awid),
        .m_axi_awcache(ae_axi_awcache),
        .m_axi_awprot(ae_axi_awprot),
        .m_axi_awlock(ae_axi_awlock),
        .m_axi_awqos(ae_axi_awqos),
        .m_axi_awvalid(ae_axi_awvalid),
        .m_axi_awready(ae_axi_awready),
        .m_axi_wdata(ae_axi_wdata),
        .m_axi_wstrb(ae_axi_wstrb),
        .m_axi_wlast(ae_axi_wlast),
        .m_axi_wvalid(ae_axi_wvalid),
        .m_axi_wready(ae_axi_wready),
        .m_axi_bresp(ae_axi_bresp),
        .m_axi_bid(ae_axi_bid),
        .m_axi_bvalid(ae_axi_bvalid),
        .m_axi_bready(ae_axi_bready)
    );
    end else begin: grouped_attention
    attention_group_dma #(.HEADS(GROUP_HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS),.QUERY_LUTRAM(QK_QUERY_LUTRAM)) attention (
        .cmd_single(!lc_busy),
        .clk(clk),.resetn(resetn),.cmd_valid(lc_busy ? lc_attn_cmd_valid : (attn_start && !hc_busy && !gc_owned && !wide_mvm)),.cmd_ready(attn_ready),
        .cmd_tokens(lc_busy ? lc_attn_tokens : attn_tokens[12:0]),.cmd_position(lc_busy ? lc_attn_position : attn_position[12:0]),
        .cmd_q_addr(lc_busy ? lc_attn_q_addr : attn_q_addr),.cmd_k_addr(lc_busy ? lc_attn_k_addr : attn_k_addr),.cmd_v_addr(lc_busy ? lc_attn_v_addr : attn_v_addr),.cmd_y_addr(lc_busy ? lc_attn_y_addr : attn_y_addr),
        .ack(lc_busy ? lc_attn_ack : ((attn_ack && !hc_busy && !gc_owned) || (layer_accept || decoder_accept || head_accept || gc_accept))),.busy(attn_busy),.done(attn_done),.errors(attn_errors),
        .cycles(attn_cycles),.read_beats(attn_read_beats),.write_beats(attn_write_beats),.read_wait(attn_read_wait),
        .m_axi_araddr(ae_axi_araddr),
        .m_axi_arlen(ae_axi_arlen),
        .m_axi_arsize(ae_axi_arsize),
        .m_axi_arburst(ae_axi_arburst),
        .m_axi_arid(ae_axi_arid),
        .m_axi_arcache(ae_axi_arcache),
        .m_axi_arprot(ae_axi_arprot),
        .m_axi_arlock(ae_axi_arlock),
        .m_axi_arqos(ae_axi_arqos),
        .m_axi_arvalid(ae_axi_arvalid),
        .m_axi_arready(ae_axi_arready),
        .m_axi_rdata(ae_axi_rdata),
        .m_axi_rresp(ae_axi_rresp),
        .m_axi_rid(ae_axi_rid),
        .m_axi_rlast(ae_axi_rlast),
        .m_axi_rvalid(ae_axi_rvalid),
        .m_axi_rready(ae_axi_rready),
        .m_axi_awaddr(ae_axi_awaddr),
        .m_axi_awlen(ae_axi_awlen),
        .m_axi_awsize(ae_axi_awsize),
        .m_axi_awburst(ae_axi_awburst),
        .m_axi_awid(ae_axi_awid),
        .m_axi_awcache(ae_axi_awcache),
        .m_axi_awprot(ae_axi_awprot),
        .m_axi_awlock(ae_axi_awlock),
        .m_axi_awqos(ae_axi_awqos),
        .m_axi_awvalid(ae_axi_awvalid),
        .m_axi_awready(ae_axi_awready),
        .m_axi_wdata(ae_axi_wdata),
        .m_axi_wstrb(ae_axi_wstrb),
        .m_axi_wlast(ae_axi_wlast),
        .m_axi_wvalid(ae_axi_wvalid),
        .m_axi_wready(ae_axi_wready),
        .m_axi_bresp(ae_axi_bresp),
        .m_axi_bid(ae_axi_bid),
        .m_axi_bvalid(ae_axi_bvalid),
        .m_axi_bready(ae_axi_bready)
    );
    end
    logic [39:0] vec_a_addr, vec_b_addr, vec_y_addr;
    logic [31:0] vec_length, vec_epsilon, vec_position;
    logic vec_ready, vec_done;
    logic [6:0] vec_errors;
    logic [31:0] vec_cycles, vec_read_beats, vec_write_beats, vec_read_wait, vec_inverse;
    wire [9:0] irq_sources = {gc_done || gc_output_valid || gc_faulted, hc_done && !lc_busy && !gc_owned, dc_done && !hc_busy && !gc_owned, lc_done && !dc_busy && !hc_busy && !gc_owned,
                              attn_done && !parent_busy, vec_done && !parent_busy,
                              mvm_done && !parent_busy, ddr_done && !parent_busy, dot_out_valid, software_irq};
    wire vec_start = write_execute && awaddr == 16'h0300 && wstrb[0] && wdata[0];
    wire vec_ack = write_execute && awaddr == 16'h0338 && wstrb[0] && wdata[0];
    // HP2 belongs to the head until all four children drain; otherwise vector DMA.
    logic [39:0] ve_axi_araddr;
    logic [7:0] ve_axi_arlen;
    logic [2:0] ve_axi_arsize;
    logic [1:0] ve_axi_arburst;
    logic [5:0] ve_axi_arid;
    logic [3:0] ve_axi_arcache;
    logic [2:0] ve_axi_arprot;
    logic ve_axi_arlock;
    logic [3:0] ve_axi_arqos;
    logic ve_axi_arvalid;
    logic ve_axi_arready;
    logic [127:0] ve_axi_rdata;
    logic [1:0] ve_axi_rresp;
    logic [5:0] ve_axi_rid;
    logic ve_axi_rlast;
    logic ve_axi_rvalid;
    logic ve_axi_rready;
    logic [39:0] ve_axi_awaddr;
    logic [7:0] ve_axi_awlen;
    logic [2:0] ve_axi_awsize;
    logic [1:0] ve_axi_awburst;
    logic [5:0] ve_axi_awid;
    logic [3:0] ve_axi_awcache;
    logic [2:0] ve_axi_awprot;
    logic ve_axi_awlock;
    logic [3:0] ve_axi_awqos;
    logic ve_axi_awvalid;
    logic ve_axi_awready;
    logic [127:0] ve_axi_wdata;
    logic [15:0] ve_axi_wstrb;
    logic ve_axi_wlast;
    logic ve_axi_wvalid;
    logic ve_axi_wready;
    logic [1:0] ve_axi_bresp;
    logic [5:0] ve_axi_bid;
    logic ve_axi_bvalid;
    logic ve_axi_bready;
`ifdef BITNET_CHANNEL_PORTS
    vector_dma #(.LANES(VECTOR_LANES)) vec (
`else
    vector_dma vec (
`endif
        .clk(clk), .resetn(resetn), .cmd_valid(lc_busy ? lc_vec_cmd_valid : (vec_start && !hc_busy && !gc_owned && !wide_mvm)), .cmd_ready(vec_ready),
        .cmd_op(lc_busy ? lc_vec_op : wdata[3:1]), .cmd_length(lc_busy ? lc_vec_length : vec_length[15:0]), .cmd_epsilon(lc_busy ? lc_vec_epsilon : vec_epsilon),
        .cmd_position(lc_busy ? lc_vec_position : vec_position[15:0]),
        .cmd_a_addr(lc_busy ? lc_vec_a_addr : vec_a_addr), .cmd_b_addr(lc_busy ? lc_vec_b_addr : vec_b_addr), .cmd_y_addr(lc_busy ? lc_vec_y_addr : vec_y_addr),
        .ack(lc_busy ? lc_vec_ack : ((vec_ack && !hc_busy && !gc_owned) || (layer_accept || decoder_accept || head_accept || gc_accept))), .busy(vec_busy), .done(vec_done), .errors(vec_errors),
        .cycles(vec_cycles), .read_beats(vec_read_beats), .write_beats(vec_write_beats),
        .read_wait(vec_read_wait), .inverse(vec_inverse),
        .m_axi_araddr(ve_axi_araddr),
        .m_axi_arlen(ve_axi_arlen),
        .m_axi_arsize(ve_axi_arsize),
        .m_axi_arburst(ve_axi_arburst),
        .m_axi_arid(ve_axi_arid),
        .m_axi_arcache(ve_axi_arcache),
        .m_axi_arprot(ve_axi_arprot),
        .m_axi_arlock(ve_axi_arlock),
        .m_axi_arqos(ve_axi_arqos),
        .m_axi_arvalid(ve_axi_arvalid),
        .m_axi_arready(ve_axi_arready),
        .m_axi_rdata(ve_axi_rdata),
        .m_axi_rresp(ve_axi_rresp),
        .m_axi_rid(ve_axi_rid),
        .m_axi_rlast(ve_axi_rlast),
        .m_axi_rvalid(ve_axi_rvalid),
        .m_axi_rready(ve_axi_rready),
        .m_axi_awaddr(ve_axi_awaddr),
        .m_axi_awlen(ve_axi_awlen),
        .m_axi_awsize(ve_axi_awsize),
        .m_axi_awburst(ve_axi_awburst),
        .m_axi_awid(ve_axi_awid),
        .m_axi_awcache(ve_axi_awcache),
        .m_axi_awprot(ve_axi_awprot),
        .m_axi_awlock(ve_axi_awlock),
        .m_axi_awqos(ve_axi_awqos),
        .m_axi_awvalid(ve_axi_awvalid),
        .m_axi_awready(ve_axi_awready),
        .m_axi_wdata(ve_axi_wdata),
        .m_axi_wstrb(ve_axi_wstrb),
        .m_axi_wlast(ve_axi_wlast),
        .m_axi_wvalid(ve_axi_wvalid),
        .m_axi_wready(ve_axi_wready),
        .m_axi_bresp(ve_axi_bresp),
        .m_axi_bid(ve_axi_bid),
        .m_axi_bvalid(ve_axi_bvalid),
        .m_axi_bready(ve_axi_bready)
    );

    assign layer_request=write_execute && awaddr==16'h0500 && wstrb[0] && wdata[0];
    assign layer_available=lc_cmd_ready && !gc_owned && !ddr_busy && !mvm_busy && !vec_busy && !attn_busy && !hc_busy;
    assign layer_accept=layer_request && layer_available;
    assign layer_ack=write_execute && awaddr==16'h0538 && wstrb[0] && wdata[0];
    assign decoder_request=write_execute && awaddr==16'h0600 && wstrb[0] && wdata[0];
    assign decoder_accept=decoder_request && dc_ready && !gc_owned;
    assign decoder_ack=write_execute && awaddr==16'h0628 && wstrb[0] && wdata[0];
    assign head_request=write_execute && awaddr==16'h0700 && wstrb[0] && wdata[0];
    assign head_available=hc_ready && !gc_owned && !lc_busy && !ddr_busy && !mvm_busy && !vec_busy && !attn_busy;
    assign head_accept=head_request && head_available;
    assign head_ack=write_execute && awaddr==16'h073c && wstrb[0] && wdata[0];
    assign gc_request=write_execute && awaddr==16'h0800 && wstrb[0] && wdata[0];
    assign gc_available=gc_ready && !lc_busy && !hc_busy && !ddr_busy && !mvm_busy && !vec_busy && !attn_busy &&
        !gc_pop_pending && !(s_axi_arvalid && s_axi_arready && s_axi_araddr==16'h080c);
    assign gc_accept=gc_request && gc_available;
    assign gc_ack=write_execute && awaddr==16'h082c && wstrb[0] && wdata[0];
    assign gc_append_request=write_execute && awaddr==16'h0808 && wstrb==4'hf;
    assign gc_append_available=gc_append_ready && !lc_busy && !hc_busy && !ddr_busy && !mvm_busy && !vec_busy && !attn_busy;
`ifdef BITNET_CHANNEL_PORTS
    // U55C: a generation fault keeps the decoder's error fields for the host.
    generation_controller #(.LATCH_DECODER_FAULT(1)) generation (
`else
    generation_controller generation (
`endif
        .clk(clk),.resetn(resetn),.append_valid(gc_append_request && gc_append_available),
        .append_token(wdata),.append_ready(gc_append_ready),
        .cmd_valid(gc_accept),.cmd_clear(wdata[1]),.cmd_limit(gc_limit[12:0]),.cmd_ready(gc_ready),
        .ack(gc_ack || layer_accept || decoder_accept || head_accept),
        .busy(gc_busy),.done(gc_done),.faulted(gc_faulted),.errors(gc_errors),.stop_reason(gc_stop),
        .append_position(gc_append),.processing_position(gc_process),.prompt_boundary(gc_prompt),
        .generated_count(gc_generated),.cycles(gc_cycles),.output_valid(gc_output_valid),
        .output_ready(gc_pop_pending && s_axi_rvalid && s_axi_rready),.output_token(gc_output_token),
        .dec_cmd_valid(gc_dec_cmd),.dec_cmd_ready(dc_ready),.dec_clear(gc_dec_clear),.dec_ack(gc_dec_ack),
        .dec_token(gc_dec_token),.dec_position(gc_dec_position),.dec_done(dc_done),
        .dec_error(dc_faulted || |dc_errors),.dec_prefix(dc_valid_tokens),.dec_result_addr(dc_result_addr),
        .head_cmd_valid(gc_head_cmd),.head_cmd_ready(hc_ready),.head_ack(gc_head_ack),
        .head_hidden_addr(gc_hidden_addr),.head_done(hc_done),.head_error(|hc_errors),.head_token(hc_token)
    );
    decoder_engine #(.GROUP_HEADS(GROUP_HEADS),.CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE)) layer (
        .engines_idle(!ddr_busy && !mvm_busy && !vec_busy && !attn_busy && !hc_busy),
        .cmd_valid(gc_busy ? gc_dec_cmd : decoder_accept),.cmd_ready(dc_ready),.cmd_clear(gc_busy ? gc_dec_clear : wdata[1]),
        .cmd_token(gc_busy ? gc_dec_token : decoder_token),.cmd_position(gc_busy ? gc_dec_position : decoder_position[12:0]),.ack(gc_busy ? gc_dec_ack : ((decoder_ack && !hc_busy && !gc_owned) || head_accept || gc_accept)),
        .busy(dc_busy),.done(dc_done),.faulted(dc_faulted),.errors(dc_errors),
        .embedding_errors(dc_embedding_errors),.layer_errors(dc_layer_errors),.norm_errors(dc_norm_errors),
        .active_stage(dc_active_stage),.completed_layers(dc_completed_layers),.stage_done(dc_stage_done),
        .valid_tokens(dc_valid_tokens),.cycles(dc_cycles),.result_addr(dc_result_addr),
        .clk(clk),
        .resetn(resetn),
        .direct_cmd_valid(layer_accept),
        .direct_cmd_ready(lc_cmd_ready),
        .direct_cmd_clear(wdata[1]),
        .direct_cmd_layer(layer_index[5:0]),
        .direct_cmd_position(layer_position[12:0]),
        .direct_cmd_x_addr(layer_x_addr),
        .direct_cmd_y_addr(layer_y_addr),
        .direct_cmd_workspace_addr(layer_workspace_addr),
        .direct_ack((layer_ack && !hc_busy && !gc_owned) || head_accept || gc_accept),
        .direct_busy(lc_direct_busy),
        .direct_done(lc_done),
        .direct_faulted(lc_faulted),
        .direct_errors(lc_errors),
        .direct_vector_errors(lc_vector_errors),
        .direct_matvec_errors(lc_matvec_errors),
        .direct_multihead_errors(lc_multihead_errors),
        .direct_cache_errors(lc_cache_errors),
        .direct_copy_errors(lc_copy_errors),
        .direct_attention_errors(lc_attention_errors),
        .direct_active_stage(lc_active_stage),
        .direct_completed_stages(lc_completed_stages),
        .direct_stage_done(lc_stage_done),
        .direct_cycles(lc_cycles),
        .vec_cmd_valid(lc_vec_cmd_valid),
        .vec_cmd_ready(vec_ready),
        .vec_op(lc_vec_op),
        .vec_length(lc_vec_length),
        .vec_position(lc_vec_position),
        .vec_epsilon(lc_vec_epsilon),
        .vec_a_addr(lc_vec_a_addr),
        .vec_b_addr(lc_vec_b_addr),
        .vec_y_addr(lc_vec_y_addr),
        .vec_ack(lc_vec_ack),
        .vec_done(vec_done),
        .vec_result_errors(vec_errors),
        .mv_cmd_valid(lc_mv_cmd_valid),
        .mv_cmd_ready(mvm_ready),
        .mv_activation_addr(lc_mv_activation_addr),
        .mv_weight_addr(lc_mv_weight_addr),
        .mv_result_addr(lc_mv_result_addr),
        .mv_scale_addr(lc_mv_scale_addr),
        .mv_cols(lc_mv_cols),
        .mv_rows(lc_mv_rows),
        .mv_weight_scale(lc_mv_weight_scale),
        .mv_int16(lc_mv_int16),
        .mv_bf16_input(lc_mv_bf16_input),
        .mv_bf16_output(lc_mv_bf16_output),
        .mv_scale_from_ddr(lc_mv_scale_from_ddr),
        .mv_shift(lc_mv_shift),
        .mv_ack(lc_mv_ack),
        .mv_done(mvm_done),
        .mv_result_errors(mvm_errors),
        .attn_cmd_valid(lc_attn_cmd_valid),
        .attn_cmd_ready(attn_ready),
        .attn_q_addr(lc_attn_q_addr),
        .attn_k_addr(lc_attn_k_addr),
        .attn_v_addr(lc_attn_v_addr),
        .attn_y_addr(lc_attn_y_addr),
        .attn_tokens(lc_attn_tokens),
        .attn_position(lc_attn_position),
        .attn_ack(lc_attn_ack),
        .attn_done(attn_done),
        .attn_result_errors(attn_errors)
    );

    assign s_axi_awready = resetn && !aw_pending && !s_axi_bvalid;
    assign s_axi_wready = resetn && !w_pending && !s_axi_bvalid;
`ifdef BITNET_CHANNEL_PORTS
    assign s_axi_arready = resetn && !s_axi_rvalid && !bw_pending;
`else
    assign s_axi_arready = resetn && !s_axi_rvalid;
`endif
    assign irq = |(irq_enable & irq_sources);
    assign dot_in_valid = write_execute && awaddr == 16'h0054 && wstrb[0] && wdata[0];
    assign dot_out_ready = s_axi_rvalid && s_axi_rready && read_pop;
`ifdef BITNET_CHANNEL_PORTS
    if (REGISTER_DOT!=0) begin : register_dot
        ternary_dot dot (
            .clk(clk), .resetn(resetn), .in_valid(dot_in_valid), .in_ready(dot_in_ready),
            .in_activations(activations), .in_weights(weights), .in_last(wdata[1]),
            .out_valid(dot_out_valid), .out_ready(dot_out_ready), .out_sum(dot_sum),
            .out_error(dot_error)
        );
    end else begin : no_register_dot
        assign dot_in_ready=0;
        assign dot_out_valid=0;
        assign dot_sum=0;
        assign dot_error=0;
    end
`else
    ternary_dot dot (
        .clk(clk), .resetn(resetn), .in_valid(dot_in_valid), .in_ready(dot_in_ready),
        .in_activations(activations), .in_weights(weights), .in_last(wdata[1]),
        .out_valid(dot_out_valid), .out_ready(dot_out_ready), .out_sum(dot_sum),
        .out_error(dot_error)
    );
`endif

    // Per-port bandwidth block for the per-channel mapping: 0x0a00 + 0x20*port.
    wire [15:0] bw_offset=s_axi_araddr-16'h0a00;
    wire bw_block=WIDE && s_axi_araddr>=16'h0a00 && bw_offset[15:5]<BW_PORTS && s_axi_araddr[1:0]==0 && bw_offset[4:2]<5;
    wire [$clog2(BW_PORTS)-1:0] bw_port=bw_offset[5 +: $clog2(BW_PORTS)];
`ifdef BITNET_CHANNEL_PORTS
    // Bandwidth counter reads answer one cycle late from latched selects: the
    // direct 90-way counter mux into s_axi_rdata missed 245 MHz post-route.
    wire [15:0] bw_legacy_offset=s_axi_araddr-16'h0920;
    wire bw_legacy=s_axi_araddr>=16'h0920 && s_axi_araddr<16'h09a0 && s_axi_araddr[1:0]==0 && bw_legacy_offset[4:2]<5;
`endif

    function automatic [31:0] merge_bytes(input [31:0] old_value, new_value,
                                         input [3:0] strobes);
        for (int byte_index = 0; byte_index < 4; byte_index++)
            merge_bytes[byte_index*8 +: 8] = strobes[byte_index] ?
                new_value[byte_index*8 +: 8] : old_value[byte_index*8 +: 8];
    endfunction

    always_ff @(posedge clk) begin
        if (!resetn) begin
            aw_pending <= 0;
            w_pending <= 0;
            awaddr <= 0;
            wdata <= 0;
            wstrb <= 0;
            s_axi_bvalid <= 0;
            s_axi_bresp <= 0;
            s_axi_rvalid <= 0;
            s_axi_rresp <= 0;
            s_axi_rdata <= 0;
            mvm_activation_addr <= 0; mvm_weight_addr <= 0; mvm_result_addr <= 0; mvm_dimensions <= 0;
            mvm_int16 <= 0;
            mvm_bf16_output <= 0; mvm_scaling <= 0;
            mvm_bf16_input <= 0;
            ddr_addr <= 0; ddr_bytes <= 0; ddr_seed <= 0;
            attn_q_addr<=0; attn_k_addr<=0; attn_v_addr<=0; attn_y_addr<=0;
            attn_tokens<=0; attn_position<=0;
            layer_x_addr<=0; layer_y_addr<=0; layer_workspace_addr<=0;
            layer_index<=0; layer_position<=0;
            vec_a_addr <= 0; vec_b_addr <= 0; vec_y_addr <= 0;
            vec_length <= 0; vec_epsilon <= 0; vec_position <= 0;
            scratch <= 0;
            ticks <= 0;
            weights <= 0;
            activations <= 0;
            irq_enable <= 0;
            decoder_token<=0; decoder_position<=0; gc_limit<=1;
            head_hidden_addr<=0; head_logits_addr<=0; head_first_row<=0; head_rows<=128256;
            software_irq <= 0;
            read_pop <= 0; gc_pop_pending<=0;
`ifdef BITNET_CHANNEL_PORTS
            bw_pending <= 0;
`endif
        end else begin
            ticks <= ticks + 1;
            if (s_axi_awvalid && s_axi_awready) begin
                aw_pending <= 1;
                awaddr <= s_axi_awaddr;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_pending <= 1;
                wdata <= s_axi_wdata;
                wstrb <= s_axi_wstrb;
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 0;
            if (write_execute) begin
                aw_pending <= 0;
                w_pending <= 0;
                s_axi_bvalid <= 1;
                s_axi_bresp <= 0;
                case (awaddr)
                    16'h0010: scratch <= merge_bytes(scratch, wdata, wstrb);
                    16'h0014: begin
                        if (wstrb[0]) irq_enable[7:0] <= wdata[7:0];
                        if (wstrb[1]) irq_enable[9:8] <= wdata[9:8];
                    end
                    16'h0018: if (wstrb[0] && wdata[0]) software_irq <= 0;
                    16'h001c: if (wstrb[0] && wdata[0]) software_irq <= 1;
                    16'h0040: activations[31:0] <= merge_bytes(activations[31:0], wdata, wstrb);
                    16'h0044: activations[63:32] <= merge_bytes(activations[63:32], wdata, wstrb);
                    16'h0048: activations[95:64] <= merge_bytes(activations[95:64], wdata, wstrb);
                    16'h004c: activations[127:96] <= merge_bytes(activations[127:96], wdata, wstrb);
                    16'h0050: weights <= merge_bytes(weights, wdata, wstrb);
                    16'h0054: if (dot_in_valid && !dot_in_ready) s_axi_bresp <= 2'b10;
                    16'h0100: if (ddr_start && (!ddr_ready || parent_busy || mvm_busy)) s_axi_bresp <= 2'b10;
                    16'h0108: ddr_addr[31:0] <= merge_bytes(ddr_addr[31:0], wdata, wstrb);
                    16'h010c: if (wstrb[0]) ddr_addr[39:32] <= wdata[7:0];
                    16'h0110: ddr_bytes <= merge_bytes(ddr_bytes, wdata, wstrb);
                    16'h0114: ddr_seed <= merge_bytes(ddr_seed, wdata, wstrb);
                    16'h0130: if(ddr_ack && parent_busy) s_axi_bresp<=2'b10;

                    16'h0200: if (mvm_start && (!mvm_ready || parent_busy || ddr_busy || (MVM_PORTS==4 && (vec_busy || attn_busy)))) s_axi_bresp <= 2'b10;
                    16'h0208: mvm_activation_addr[31:0] <= merge_bytes(mvm_activation_addr[31:0], wdata, wstrb);
                    16'h020c: if (wstrb[0]) mvm_activation_addr[39:32] <= wdata[7:0];
                    16'h0210: mvm_weight_addr[31:0] <= merge_bytes(mvm_weight_addr[31:0], wdata, wstrb);
                    16'h0214: if (wstrb[0]) mvm_weight_addr[39:32] <= wdata[7:0];
                    16'h0218: mvm_result_addr[31:0] <= merge_bytes(mvm_result_addr[31:0], wdata, wstrb);
                    16'h021c: if (wstrb[0]) mvm_result_addr[39:32] <= wdata[7:0];
                    16'h0220: mvm_dimensions <= merge_bytes(mvm_dimensions, wdata, wstrb);
                    16'h023c: if (wstrb[0]) begin mvm_int16 <= wdata[0]; mvm_bf16_output <= wdata[1]; mvm_bf16_input <= wdata[2]; end
                    16'h0240: mvm_scaling <= merge_bytes(mvm_scaling,wdata,wstrb) & 32'hffff01ff;
                    16'h0238: if(mvm_ack && parent_busy) s_axi_bresp<=2'b10;

                    16'h0300: if (vec_start && (!vec_ready || parent_busy || wide_mvm)) s_axi_bresp <= 2'b10;
                    16'h0308: vec_a_addr[31:0] <= merge_bytes(vec_a_addr[31:0], wdata, wstrb);
                    16'h030c: if (wstrb[0]) vec_a_addr[39:32] <= wdata[7:0];
                    16'h0310: vec_b_addr[31:0] <= merge_bytes(vec_b_addr[31:0], wdata, wstrb);
                    16'h0314: if (wstrb[0]) vec_b_addr[39:32] <= wdata[7:0];
                    16'h0318: vec_y_addr[31:0] <= merge_bytes(vec_y_addr[31:0], wdata, wstrb);
                    16'h031c: if (wstrb[0]) vec_y_addr[39:32] <= wdata[7:0];
                    16'h0320: vec_length <= merge_bytes(vec_length, wdata, wstrb) & 32'h0000ffff;
                    16'h0324: vec_epsilon <= merge_bytes(vec_epsilon, wdata, wstrb);
                    16'h0340: vec_position <= merge_bytes(vec_position, wdata, wstrb) & 32'h0000ffff;
                    16'h0400: if(attn_start && (!attn_ready || parent_busy || wide_mvm)) s_axi_bresp<=2'b10;
                    16'h0408: attn_q_addr[31:0]<=merge_bytes(attn_q_addr[31:0],wdata,wstrb);
                    16'h040c: if(wstrb[0]) attn_q_addr[39:32]<=wdata[7:0];
                    16'h0410: attn_k_addr[31:0]<=merge_bytes(attn_k_addr[31:0],wdata,wstrb);
                    16'h0414: if(wstrb[0]) attn_k_addr[39:32]<=wdata[7:0];
                    16'h0418: attn_v_addr[31:0]<=merge_bytes(attn_v_addr[31:0],wdata,wstrb);
                    16'h041c: if(wstrb[0]) attn_v_addr[39:32]<=wdata[7:0];
                    16'h0420: attn_y_addr[31:0]<=merge_bytes(attn_y_addr[31:0],wdata,wstrb);
                    16'h0424: if(wstrb[0]) attn_y_addr[39:32]<=wdata[7:0];
                    16'h0428: attn_tokens<=merge_bytes(attn_tokens,wdata,wstrb)&32'h1fff;
                    16'h042c: attn_position<=merge_bytes(attn_position,wdata,wstrb)&32'h1fff;
                    16'h0440: if(attn_ack && parent_busy) s_axi_bresp<=2'b10;
                    16'h0338: if(vec_ack && parent_busy) s_axi_bresp<=2'b10;
                    16'h0500: if(layer_request && !layer_available) s_axi_bresp<=2'b10;
                    16'h0508: layer_x_addr[31:0]<=merge_bytes(layer_x_addr[31:0],wdata,wstrb);
                    16'h050c: if(wstrb[0]) layer_x_addr[39:32]<=wdata[7:0];
                    16'h0510: layer_y_addr[31:0]<=merge_bytes(layer_y_addr[31:0],wdata,wstrb);
                    16'h0514: if(wstrb[0]) layer_y_addr[39:32]<=wdata[7:0];
                    16'h0518: layer_workspace_addr[31:0]<=merge_bytes(layer_workspace_addr[31:0],wdata,wstrb);
                    16'h051c: if(wstrb[0]) layer_workspace_addr[39:32]<=wdata[7:0];
                    16'h0520: layer_index<=merge_bytes(layer_index,wdata,wstrb)&32'h3f;
                    16'h0524: layer_position<=merge_bytes(layer_position,wdata,wstrb)&32'h1fff;
                    16'h0600: if(decoder_request && (!dc_ready || gc_owned)) s_axi_bresp<=2'b10;
                    16'h0608: decoder_token<=merge_bytes(decoder_token,wdata,wstrb);
                    16'h060c: decoder_position<=merge_bytes(decoder_position,wdata,wstrb)&32'h1fff;
                    16'h0628: ; // Busy decoder ACK is ignored.
                    16'h0700: if(head_request && !head_available) s_axi_bresp<=2'b10;
                    16'h0708: head_hidden_addr[31:0]<=merge_bytes(head_hidden_addr[31:0],wdata,wstrb);
                    16'h070c: if(wstrb[0]) head_hidden_addr[39:32]<=wdata[7:0];
                    16'h0710: head_logits_addr[31:0]<=merge_bytes(head_logits_addr[31:0],wdata,wstrb);
                    16'h0714: if(wstrb[0]) head_logits_addr[39:32]<=wdata[7:0];
                    16'h0718: head_first_row<=merge_bytes(head_first_row,wdata,wstrb);
                    16'h071c: head_rows<=merge_bytes(head_rows,wdata,wstrb);
                    16'h0800: if(gc_request && !gc_available) s_axi_bresp<=2'b10;
                    16'h0808: if(wstrb!=0 && (wstrb!=4'hf || !gc_append_available)) s_axi_bresp<=2'b10;
                    16'h0810: gc_limit<=merge_bytes(gc_limit,wdata,wstrb)&32'h1fff;
                    16'h082c: ; // Busy ACK cannot discard output or clear faults.
                    16'h073c: ; // Busy head ACK cannot release AXI ownership.
                    16'h0538: ; // Busy layer ACK is ignored; it cannot release ownership.
                    default: s_axi_bresp <= 2'b10;
                endcase
            end
            if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 0;
                read_pop <= 0; gc_pop_pending<=0;
            end
`ifdef BITNET_CHANNEL_PORTS
            if (bw_pending) begin
                bw_pending <= 0;
                s_axi_rvalid <= 1;
                case (bw_sel_idx)
                    3'd0: s_axi_rdata<=bw_reads[bw_sel_port];
                    3'd1: s_axi_rdata<=bw_writes[bw_sel_port];
                    3'd2: s_axi_rdata<=bw_backpressure[bw_sel_port];
                    3'd3: s_axi_rdata<=bw_wait[bw_sel_port];
                    default: s_axi_rdata<=bw_arstall[bw_sel_port];
                endcase
            end
`endif
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1;
                s_axi_rresp <= 0;
                s_axi_rdata <= 0;
                read_pop <= 0; gc_pop_pending<=0;
                case (s_axi_araddr)
                    16'h0000: s_axi_rdata <= 32'h424e5431;
                    16'h0004: s_axi_rdata <= 1;
                    16'h0008: s_axi_rdata <= 65535; // Bit 15: passive HP bandwidth counters
                    16'h000c: s_axi_rdata <= bitnet_board_pkg::PL_CLOCK_HZ;
                    16'h0010: s_axi_rdata <= scratch;
                    16'h0014: s_axi_rdata <= {22'd0, irq_enable};
                    16'h0018: s_axi_rdata <= {22'd0, irq_sources};
                    16'h0020: s_axi_rdata <= ticks;
                    16'h0024: s_axi_rdata <= bitnet_model_pkg::MODEL_ABI;
                    16'h0040: s_axi_rdata <= activations[31:0];
                    16'h0044: s_axi_rdata <= activations[63:32];
                    16'h0048: s_axi_rdata <= activations[95:64];
                    16'h004c: s_axi_rdata <= activations[127:96];
                    16'h0050: s_axi_rdata <= weights;
                    16'h0058: s_axi_rdata <= {29'd0, dot_error, dot_out_valid, dot_in_ready};
                    16'h005c: begin
                        if (dot_out_valid) begin
                            s_axi_rdata <= dot_sum;
                            // Side effect occurs on R acceptance, so stalled
                            // reads cannot pop a result or change returned data.
                            read_pop <= 1;
                        end else s_axi_rresp <= 2'b10;
                    end
                    16'h0104: s_axi_rdata <= {27'd0, ddr_errors, ddr_done, ddr_busy};
                    16'h0108: s_axi_rdata <= ddr_addr[31:0];
                    16'h010c: s_axi_rdata <= {24'd0, ddr_addr[39:32]};
                    16'h0110: s_axi_rdata <= ddr_bytes;
                    16'h0114: s_axi_rdata <= ddr_seed;
                    16'h0118: s_axi_rdata <= ddr_cycles;
                    16'h011c: s_axi_rdata <= ddr_beats;
                    16'h0120: s_axi_rdata <= ddr_as;
                    16'h0124: s_axi_rdata <= ddr_ds;
                    16'h0128: s_axi_rdata <= ddr_wait;
                    16'h012c: s_axi_rdata <= ddr_mismatches;
                    16'h0134: s_axi_rdata <= ddr_checksum;
                    16'h0138: s_axi_rdata <= {16'd16, 16'd8}; // burst beats, outstanding
                    16'h0204: s_axi_rdata <= {21'd0, mvm_errors, mvm_done, mvm_busy};
                    16'h0208: s_axi_rdata <= mvm_activation_addr[31:0];
                    16'h020c: s_axi_rdata <= {24'd0, mvm_activation_addr[39:32]};
                    16'h0210: s_axi_rdata <= mvm_weight_addr[31:0];
                    16'h0214: s_axi_rdata <= {24'd0, mvm_weight_addr[39:32]};
                    16'h0218: s_axi_rdata <= mvm_result_addr[31:0];
                    16'h021c: s_axi_rdata <= {24'd0, mvm_result_addr[39:32]};
                    16'h0220: s_axi_rdata <= mvm_dimensions;
                    16'h0224: s_axi_rdata <= mvm_cycles;
                    16'h0228: s_axi_rdata <= mvm_read_beats;
                    16'h022c: s_axi_rdata <= mvm_write_beats;
                    16'h0230: s_axi_rdata <= mvm_read_wait;
                    16'h0234: s_axi_rdata <= mvm_compute_stalls;
                    16'h023c: s_axi_rdata <= {29'd0,mvm_bf16_input,mvm_bf16_output,mvm_int16};
                    16'h0240: s_axi_rdata <= mvm_scaling;
                    16'h0304: s_axi_rdata <= {23'd0, vec_errors, vec_done, vec_busy};
                    16'h0308: s_axi_rdata <= vec_a_addr[31:0];
                    16'h030c: s_axi_rdata <= {24'd0, vec_a_addr[39:32]};
                    16'h0310: s_axi_rdata <= vec_b_addr[31:0];
                    16'h0314: s_axi_rdata <= {24'd0, vec_b_addr[39:32]};
                    16'h0318: s_axi_rdata <= vec_y_addr[31:0];
                    16'h031c: s_axi_rdata <= {24'd0, vec_y_addr[39:32]};
                    16'h0320: s_axi_rdata <= vec_length;
                    16'h0324: s_axi_rdata <= vec_epsilon;
                    16'h0328: s_axi_rdata <= vec_cycles;
                    16'h032c: s_axi_rdata <= vec_read_beats;
                    16'h0330: s_axi_rdata <= vec_write_beats;
                    16'h0334: s_axi_rdata <= vec_read_wait;
                    16'h033c: s_axi_rdata <= vec_inverse;
                    16'h0404: s_axi_rdata<={24'd0,attn_errors,attn_done,attn_busy};
                    16'h0408: s_axi_rdata<=attn_q_addr[31:0];
                    16'h040c: s_axi_rdata<={24'd0,attn_q_addr[39:32]};
                    16'h0410: s_axi_rdata<=attn_k_addr[31:0];
                    16'h0414: s_axi_rdata<={24'd0,attn_k_addr[39:32]};
                    16'h0418: s_axi_rdata<=attn_v_addr[31:0];
                    16'h041c: s_axi_rdata<={24'd0,attn_v_addr[39:32]};
                    16'h0420: s_axi_rdata<=attn_y_addr[31:0];
                    16'h0424: s_axi_rdata<={24'd0,attn_y_addr[39:32]};
                    16'h0428: s_axi_rdata<=attn_tokens;
                    16'h042c: s_axi_rdata<=attn_position;
                    16'h0430: s_axi_rdata<=attn_cycles;
                    16'h0434: s_axi_rdata<=attn_read_beats;
                    16'h0438: s_axi_rdata<=attn_write_beats;
                    16'h043c: s_axi_rdata<=attn_read_wait;
                    16'h0340: s_axi_rdata <= vec_position;
                    16'h0504: s_axi_rdata<={23'd0,lc_errors,lc_faulted,lc_done,lc_busy};
                    16'h0508: s_axi_rdata<=layer_x_addr[31:0];
                    16'h050c: s_axi_rdata<={24'd0,layer_x_addr[39:32]};
                    16'h0510: s_axi_rdata<=layer_y_addr[31:0];
                    16'h0514: s_axi_rdata<={24'd0,layer_y_addr[39:32]};
                    16'h0518: s_axi_rdata<=layer_workspace_addr[31:0];
                    16'h051c: s_axi_rdata<={24'd0,layer_workspace_addr[39:32]};
                    16'h0520: s_axi_rdata<=layer_index;
                    16'h0524: s_axi_rdata<=layer_position;
                    16'h0528: s_axi_rdata<=lc_cycles;
                    16'h052c: s_axi_rdata<={19'd0,lc_completed_stages,3'd0,lc_active_stage};
                    16'h0530: s_axi_rdata<={7'd0,lc_matvec_errors,9'd0,lc_vector_errors};
                    16'h0534: s_axi_rdata<={2'd0,lc_attention_errors,1'd0,lc_copy_errors,5'd0,lc_cache_errors,4'd0,lc_multihead_errors};
                    16'h053c: s_axi_rdata<=32'h26000;
                    16'h0604: s_axi_rdata<={23'd0,dc_errors,dc_faulted,dc_done,dc_busy};
                    16'h0608: s_axi_rdata<=decoder_token;
                    16'h060c: s_axi_rdata<=decoder_position;
                    16'h0610: s_axi_rdata<=dc_cycles;
                    16'h0614: s_axi_rdata<={18'd0,dc_completed_layers,2'd0,dc_active_stage};
                    16'h0618: s_axi_rdata<={19'd0,dc_valid_tokens};
                    16'h061c: s_axi_rdata<={9'd0,dc_norm_errors,2'd0,dc_layer_errors,6'd0,dc_embedding_errors};
                    16'h0620: s_axi_rdata<=dc_result_addr[31:0];
                    16'h0624: s_axi_rdata<={24'd0,dc_result_addr[39:32]};
                    16'h0704: s_axi_rdata<={26'd0,hc_errors,hc_done,hc_busy};
                    16'h0708: s_axi_rdata<=head_hidden_addr[31:0];
                    16'h070c: s_axi_rdata<={24'd0,head_hidden_addr[39:32]};
                    16'h0710: s_axi_rdata<=head_logits_addr[31:0];
                    16'h0714: s_axi_rdata<={24'd0,head_logits_addr[39:32]};
                    16'h0718: s_axi_rdata<=head_first_row;
                    16'h071c: s_axi_rdata<=head_rows;
                    16'h0720: s_axi_rdata<=hc_cycles;
                    16'h0724: s_axi_rdata<=hc_token;
                    16'h0728: s_axi_rdata<={16'd0,hc_logit};
                    16'h072c: s_axi_rdata<=hc_read_beats;
                    16'h0730: s_axi_rdata<=hc_write_beats;
                    16'h0734: s_axi_rdata<=hc_rows;
                    16'h0738: s_axi_rdata<={29'd0,hc_engine_errors};
                    16'h0804: s_axi_rdata<={23'd0,gc_owned,gc_errors,gc_output_valid,gc_faulted,gc_done,gc_busy};
                    16'h080c: if(gc_output_valid && !(gc_busy && gc_dec_clear)) begin
                        s_axi_rdata<=gc_output_token; gc_pop_pending<=1;
                    end else s_axi_rresp<=2'b10;
                    16'h0810: s_axi_rdata<=gc_limit;
                    16'h0814: s_axi_rdata<={19'd0,gc_append};
                    16'h0818: s_axi_rdata<={19'd0,gc_process};
                    16'h081c: s_axi_rdata<={19'd0,gc_prompt};
                    16'h0820: s_axi_rdata<={19'd0,gc_generated};
                    16'h0824: s_axi_rdata<=gc_cycles;
                    16'h0828: s_axi_rdata<={29'd0,gc_stop};
                    16'h0830: s_axi_rdata<={19'd0,dc_valid_tokens};
                    16'h0900: s_axi_rdata<=32'h42575031;
                    16'h0904: s_axi_rdata<=bw_cycles;
                    16'h0908: s_axi_rdata<={30'd0,bw_invalid,bw_overflow};
                    16'h090c: if(WIDE) s_axi_rdata<=BW_PORTS; else s_axi_rresp<=2'b10;
`ifndef BITNET_CHANNEL_PORTS
                    16'h0920: s_axi_rdata<=bw_reads[0];
                    16'h0924: s_axi_rdata<=bw_writes[0];
                    16'h0928: s_axi_rdata<=bw_backpressure[0];
                    16'h092c: s_axi_rdata<=bw_wait[0];
                    16'h0930: s_axi_rdata<=bw_arstall[0];
                    16'h0940: s_axi_rdata<=bw_reads[1];
                    16'h0944: s_axi_rdata<=bw_writes[1];
                    16'h0948: s_axi_rdata<=bw_backpressure[1];
                    16'h094c: s_axi_rdata<=bw_wait[1];
                    16'h0950: s_axi_rdata<=bw_arstall[1];
                    16'h0960: s_axi_rdata<=bw_reads[2];
                    16'h0964: s_axi_rdata<=bw_writes[2];
                    16'h0968: s_axi_rdata<=bw_backpressure[2];
                    16'h096c: s_axi_rdata<=bw_wait[2];
                    16'h0970: s_axi_rdata<=bw_arstall[2];
                    16'h0980: s_axi_rdata<=bw_reads[3];
                    16'h0984: s_axi_rdata<=bw_writes[3];
                    16'h0988: s_axi_rdata<=bw_backpressure[3];
                    16'h098c: s_axi_rdata<=bw_wait[3];
                    16'h0990: s_axi_rdata<=bw_arstall[3];
`endif
`ifdef BITNET_CHANNEL_PORTS
                    default: if (bw_block || bw_legacy) begin
                        s_axi_rvalid <= 0;
                        bw_pending <= 1;
                        bw_sel_port <= bw_legacy ? $clog2(BW_PORTS)'(bw_legacy_offset[6:5]) : bw_port;
                        bw_sel_idx <= bw_legacy ? bw_legacy_offset[4:2] : bw_offset[4:2];
                    end else s_axi_rresp <= 2'b10;
`else
                    default: if(bw_block) case(bw_offset[4:2])
                        3'd0: s_axi_rdata<=bw_reads[bw_port];
                        3'd1: s_axi_rdata<=bw_writes[bw_port];
                        3'd2: s_axi_rdata<=bw_backpressure[bw_port];
                        3'd3: s_axi_rdata<=bw_wait[bw_port];
                        default: s_axi_rdata<=bw_arstall[bw_port];
                    endcase else s_axi_rresp <= 2'b10;
`endif
                endcase
            end
        end
    end
    // ------------------------------------------------------------------
    // Port ownership. Exactly one of the two blocks below is elaborated.
    // Rule in both: requests come from the LM head while hc_busy, else from the
    // matvec (or the port's own engine); valid/ready responses reach only the
    // current owner; response payload is broadcast. All engines use ID 0 and
    // drain before busy drops, and command gating keeps two owners from being
    // active, so switching on busy is safe.
    // ------------------------------------------------------------------
    if(!WIDE) begin : kv260_ports
    // KV260: four PS HP ports, hand-written. HP0 m_axi: head 0 > matvec lane 1 >
    // DDR test. HP1 mvm_axi: head 1 > matvec lane 0. HP2 vec_axi: head 2 > matvec
    // lane 2 (four-port matvec only) > vector. HP3 attn_axi: head 3 > matvec
    // lane 3 (four-port matvec only) > attention.
    assign m_axi_araddr=hc_busy ? hc_axi_araddr[0] : mvm_busy ? mv_axi_araddr[1] : dd_axi_araddr;
    assign mvm_axi_araddr=hc_busy ? hc_axi_araddr[1] : mv_axi_araddr[0];
    assign m_axi_arlen=hc_busy ? hc_axi_arlen[0] : mvm_busy ? mv_axi_arlen[1] : dd_axi_arlen;
    assign mvm_axi_arlen=hc_busy ? hc_axi_arlen[1] : mv_axi_arlen[0];
    assign m_axi_arsize=hc_busy ? hc_axi_arsize[0] : mvm_busy ? mv_axi_arsize[1] : dd_axi_arsize;
    assign mvm_axi_arsize=hc_busy ? hc_axi_arsize[1] : mv_axi_arsize[0];
    assign m_axi_arburst=hc_busy ? hc_axi_arburst[0] : mvm_busy ? mv_axi_arburst[1] : dd_axi_arburst;
    assign mvm_axi_arburst=hc_busy ? hc_axi_arburst[1] : mv_axi_arburst[0];
    assign m_axi_arid=hc_busy ? hc_axi_arid[0] : mvm_busy ? mv_axi_arid[1] : dd_axi_arid;
    assign mvm_axi_arid=hc_busy ? hc_axi_arid[1] : mv_axi_arid[0];
    assign m_axi_arcache=hc_busy ? hc_axi_arcache[0] : mvm_busy ? mv_axi_arcache[1] : dd_axi_arcache;
    assign mvm_axi_arcache=hc_busy ? hc_axi_arcache[1] : mv_axi_arcache[0];
    assign m_axi_arprot=hc_busy ? hc_axi_arprot[0] : mvm_busy ? mv_axi_arprot[1] : dd_axi_arprot;
    assign mvm_axi_arprot=hc_busy ? hc_axi_arprot[1] : mv_axi_arprot[0];
    assign m_axi_arlock=hc_busy ? hc_axi_arlock[0] : mvm_busy ? mv_axi_arlock[1] : dd_axi_arlock;
    assign mvm_axi_arlock=hc_busy ? hc_axi_arlock[1] : mv_axi_arlock[0];
    assign m_axi_arqos=hc_busy ? hc_axi_arqos[0] : mvm_busy ? mv_axi_arqos[1] : dd_axi_arqos;
    assign mvm_axi_arqos=hc_busy ? hc_axi_arqos[1] : mv_axi_arqos[0];
    assign m_axi_arvalid=hc_busy ? hc_axi_arvalid[0] : mvm_busy ? mv_axi_arvalid[1] : dd_axi_arvalid;
    assign mvm_axi_arvalid=hc_busy ? hc_axi_arvalid[1] : mv_axi_arvalid[0];
    assign hc_axi_arready[0]=m_axi_arready && hc_busy;
    assign hc_axi_arready[1]=mvm_axi_arready && hc_busy;
    assign hc_axi_rdata[0]=m_axi_rdata;
    assign hc_axi_rdata[1]=mvm_axi_rdata;
    assign hc_axi_rresp[0]=m_axi_rresp;
    assign hc_axi_rresp[1]=mvm_axi_rresp;
    assign hc_axi_rid[0]=m_axi_rid;
    assign hc_axi_rid[1]=mvm_axi_rid;
    assign hc_axi_rlast[0]=m_axi_rlast;
    assign hc_axi_rlast[1]=mvm_axi_rlast;
    assign hc_axi_rvalid[0]=m_axi_rvalid && hc_busy;
    assign hc_axi_rvalid[1]=mvm_axi_rvalid && hc_busy;
    assign m_axi_rready=hc_busy ? hc_axi_rready[0] : mvm_busy ? mv_axi_rready[1] : dd_axi_rready;
    assign mvm_axi_rready=hc_busy ? hc_axi_rready[1] : mv_axi_rready[0];
    assign m_axi_awaddr=hc_busy ? hc_axi_awaddr[0] : mvm_busy ? mv_axi_awaddr[1] : dd_axi_awaddr;
    assign mvm_axi_awaddr=hc_busy ? hc_axi_awaddr[1] : mv_axi_awaddr[0];
    assign m_axi_awlen=hc_busy ? hc_axi_awlen[0] : mvm_busy ? mv_axi_awlen[1] : dd_axi_awlen;
    assign mvm_axi_awlen=hc_busy ? hc_axi_awlen[1] : mv_axi_awlen[0];
    assign m_axi_awsize=hc_busy ? hc_axi_awsize[0] : mvm_busy ? mv_axi_awsize[1] : dd_axi_awsize;
    assign mvm_axi_awsize=hc_busy ? hc_axi_awsize[1] : mv_axi_awsize[0];
    assign m_axi_awburst=hc_busy ? hc_axi_awburst[0] : mvm_busy ? mv_axi_awburst[1] : dd_axi_awburst;
    assign mvm_axi_awburst=hc_busy ? hc_axi_awburst[1] : mv_axi_awburst[0];
    assign m_axi_awid=hc_busy ? hc_axi_awid[0] : mvm_busy ? mv_axi_awid[1] : dd_axi_awid;
    assign mvm_axi_awid=hc_busy ? hc_axi_awid[1] : mv_axi_awid[0];
    assign m_axi_awcache=hc_busy ? hc_axi_awcache[0] : mvm_busy ? mv_axi_awcache[1] : dd_axi_awcache;
    assign mvm_axi_awcache=hc_busy ? hc_axi_awcache[1] : mv_axi_awcache[0];
    assign m_axi_awprot=hc_busy ? hc_axi_awprot[0] : mvm_busy ? mv_axi_awprot[1] : dd_axi_awprot;
    assign mvm_axi_awprot=hc_busy ? hc_axi_awprot[1] : mv_axi_awprot[0];
    assign m_axi_awlock=hc_busy ? hc_axi_awlock[0] : mvm_busy ? mv_axi_awlock[1] : dd_axi_awlock;
    assign mvm_axi_awlock=hc_busy ? hc_axi_awlock[1] : mv_axi_awlock[0];
    assign m_axi_awqos=hc_busy ? hc_axi_awqos[0] : mvm_busy ? mv_axi_awqos[1] : dd_axi_awqos;
    assign mvm_axi_awqos=hc_busy ? hc_axi_awqos[1] : mv_axi_awqos[0];
    assign m_axi_awvalid=hc_busy ? hc_axi_awvalid[0] : mvm_busy ? mv_axi_awvalid[1] : dd_axi_awvalid;
    assign mvm_axi_awvalid=hc_busy ? hc_axi_awvalid[1] : mv_axi_awvalid[0];
    assign hc_axi_awready[0]=m_axi_awready && hc_busy;
    assign hc_axi_awready[1]=mvm_axi_awready && hc_busy;
    assign m_axi_wdata=hc_busy ? hc_axi_wdata[0] : mvm_busy ? mv_axi_wdata[1] : dd_axi_wdata;
    assign mvm_axi_wdata=hc_busy ? hc_axi_wdata[1] : mv_axi_wdata[0];
    assign m_axi_wstrb=hc_busy ? hc_axi_wstrb[0] : mvm_busy ? mv_axi_wstrb[1] : dd_axi_wstrb;
    assign mvm_axi_wstrb=hc_busy ? hc_axi_wstrb[1] : mv_axi_wstrb[0];
    assign m_axi_wlast=hc_busy ? hc_axi_wlast[0] : mvm_busy ? mv_axi_wlast[1] : dd_axi_wlast;
    assign mvm_axi_wlast=hc_busy ? hc_axi_wlast[1] : mv_axi_wlast[0];
    assign m_axi_wvalid=hc_busy ? hc_axi_wvalid[0] : mvm_busy ? mv_axi_wvalid[1] : dd_axi_wvalid;
    assign mvm_axi_wvalid=hc_busy ? hc_axi_wvalid[1] : mv_axi_wvalid[0];
    assign hc_axi_wready[0]=m_axi_wready && hc_busy;
    assign hc_axi_wready[1]=mvm_axi_wready && hc_busy;
    assign hc_axi_bresp[0]=m_axi_bresp;
    assign hc_axi_bresp[1]=mvm_axi_bresp;
    assign hc_axi_bid[0]=m_axi_bid;
    assign hc_axi_bid[1]=mvm_axi_bid;
    assign hc_axi_bvalid[0]=m_axi_bvalid && hc_busy;
    assign hc_axi_bvalid[1]=mvm_axi_bvalid && hc_busy;
    assign m_axi_bready=hc_busy ? hc_axi_bready[0] : mvm_busy ? mv_axi_bready[1] : dd_axi_bready;
    assign mvm_axi_bready=hc_busy ? hc_axi_bready[1] : mv_axi_bready[0];
    assign mv_axi_arready[0]=mvm_axi_arready && mvm_busy && !hc_busy;
    assign mv_axi_arready[1]=m_axi_arready && mvm_busy && !hc_busy;
    assign mv_axi_rdata[0]=mvm_axi_rdata;
    assign mv_axi_rdata[1]=m_axi_rdata;
    assign mv_axi_rresp[0]=mvm_axi_rresp;
    assign mv_axi_rresp[1]=m_axi_rresp;
    assign mv_axi_rid[0]=mvm_axi_rid;
    assign mv_axi_rid[1]=m_axi_rid;
    assign mv_axi_rlast[0]=mvm_axi_rlast;
    assign mv_axi_rlast[1]=m_axi_rlast;
    assign mv_axi_rvalid[0]=mvm_axi_rvalid && mvm_busy && !hc_busy;
    assign mv_axi_rvalid[1]=m_axi_rvalid && mvm_busy && !hc_busy;
    assign mv_axi_awready[0]=mvm_axi_awready && mvm_busy && !hc_busy;
    assign mv_axi_awready[1]=m_axi_awready && mvm_busy && !hc_busy;
    assign mv_axi_wready[0]=mvm_axi_wready && mvm_busy && !hc_busy;
    assign mv_axi_wready[1]=m_axi_wready && mvm_busy && !hc_busy;
    assign mv_axi_bresp[0]=mvm_axi_bresp;
    assign mv_axi_bresp[1]=m_axi_bresp;
    assign mv_axi_bid[0]=mvm_axi_bid;
    assign mv_axi_bid[1]=m_axi_bid;
    assign mv_axi_bvalid[0]=mvm_axi_bvalid && mvm_busy && !hc_busy;
    assign mv_axi_bvalid[1]=m_axi_bvalid && mvm_busy && !hc_busy;
    assign attn_axi_araddr=hc_busy ? hc_axi_araddr[3] : wide_mvm ? mv_axi_araddr[3] : ae_axi_araddr;
    assign attn_axi_arlen=hc_busy ? hc_axi_arlen[3] : wide_mvm ? mv_axi_arlen[3] : ae_axi_arlen;
    assign attn_axi_arsize=hc_busy ? hc_axi_arsize[3] : wide_mvm ? mv_axi_arsize[3] : ae_axi_arsize;
    assign attn_axi_arburst=hc_busy ? hc_axi_arburst[3] : wide_mvm ? mv_axi_arburst[3] : ae_axi_arburst;
    assign attn_axi_arid=hc_busy ? hc_axi_arid[3] : wide_mvm ? mv_axi_arid[3] : ae_axi_arid;
    assign attn_axi_arcache=hc_busy ? hc_axi_arcache[3] : wide_mvm ? mv_axi_arcache[3] : ae_axi_arcache;
    assign attn_axi_arprot=hc_busy ? hc_axi_arprot[3] : wide_mvm ? mv_axi_arprot[3] : ae_axi_arprot;
    assign attn_axi_arlock=hc_busy ? hc_axi_arlock[3] : wide_mvm ? mv_axi_arlock[3] : ae_axi_arlock;
    assign attn_axi_arqos=hc_busy ? hc_axi_arqos[3] : wide_mvm ? mv_axi_arqos[3] : ae_axi_arqos;
    assign attn_axi_arvalid=hc_busy ? hc_axi_arvalid[3] : wide_mvm ? mv_axi_arvalid[3] : ae_axi_arvalid;
    assign attn_axi_rready=hc_busy ? hc_axi_rready[3] : wide_mvm ? mv_axi_rready[3] : ae_axi_rready;
    assign attn_axi_awaddr=hc_busy ? hc_axi_awaddr[3] : wide_mvm ? mv_axi_awaddr[3] : ae_axi_awaddr;
    assign attn_axi_awlen=hc_busy ? hc_axi_awlen[3] : wide_mvm ? mv_axi_awlen[3] : ae_axi_awlen;
    assign attn_axi_awsize=hc_busy ? hc_axi_awsize[3] : wide_mvm ? mv_axi_awsize[3] : ae_axi_awsize;
    assign attn_axi_awburst=hc_busy ? hc_axi_awburst[3] : wide_mvm ? mv_axi_awburst[3] : ae_axi_awburst;
    assign attn_axi_awid=hc_busy ? hc_axi_awid[3] : wide_mvm ? mv_axi_awid[3] : ae_axi_awid;
    assign attn_axi_awcache=hc_busy ? hc_axi_awcache[3] : wide_mvm ? mv_axi_awcache[3] : ae_axi_awcache;
    assign attn_axi_awprot=hc_busy ? hc_axi_awprot[3] : wide_mvm ? mv_axi_awprot[3] : ae_axi_awprot;
    assign attn_axi_awlock=hc_busy ? hc_axi_awlock[3] : wide_mvm ? mv_axi_awlock[3] : ae_axi_awlock;
    assign attn_axi_awqos=hc_busy ? hc_axi_awqos[3] : wide_mvm ? mv_axi_awqos[3] : ae_axi_awqos;
    assign attn_axi_awvalid=hc_busy ? hc_axi_awvalid[3] : wide_mvm ? mv_axi_awvalid[3] : ae_axi_awvalid;
    assign attn_axi_wdata=hc_busy ? hc_axi_wdata[3] : wide_mvm ? mv_axi_wdata[3] : ae_axi_wdata;
    assign attn_axi_wstrb=hc_busy ? hc_axi_wstrb[3] : wide_mvm ? mv_axi_wstrb[3] : ae_axi_wstrb;
    assign attn_axi_wlast=hc_busy ? hc_axi_wlast[3] : wide_mvm ? mv_axi_wlast[3] : ae_axi_wlast;
    assign attn_axi_wvalid=hc_busy ? hc_axi_wvalid[3] : wide_mvm ? mv_axi_wvalid[3] : ae_axi_wvalid;
    assign attn_axi_bready=hc_busy ? hc_axi_bready[3] : wide_mvm ? mv_axi_bready[3] : ae_axi_bready;
    assign ae_axi_arready=attn_axi_arready && !wide_mvm && !hc_busy;
    assign ae_axi_rdata=attn_axi_rdata;
    assign ae_axi_rresp=attn_axi_rresp;
    assign ae_axi_rid=attn_axi_rid;
    assign ae_axi_rlast=attn_axi_rlast;
    assign ae_axi_rvalid=attn_axi_rvalid && !wide_mvm && !hc_busy;
    assign ae_axi_awready=attn_axi_awready && !wide_mvm && !hc_busy;
    assign ae_axi_wready=attn_axi_wready && !wide_mvm && !hc_busy;
    assign ae_axi_bresp=attn_axi_bresp;
    assign ae_axi_bid=attn_axi_bid;
    assign ae_axi_bvalid=attn_axi_bvalid && !wide_mvm && !hc_busy;
    assign mv_axi_arready[2]=vec_axi_arready && wide_mvm && !hc_busy;
    assign mv_axi_rdata[2]=vec_axi_rdata;
    assign mv_axi_rresp[2]=vec_axi_rresp;
    assign mv_axi_rid[2]=vec_axi_rid;
    assign mv_axi_rlast[2]=vec_axi_rlast;
    assign mv_axi_rvalid[2]=vec_axi_rvalid && wide_mvm && !hc_busy;
    assign mv_axi_awready[2]=vec_axi_awready && wide_mvm && !hc_busy;
    assign mv_axi_wready[2]=vec_axi_wready && wide_mvm && !hc_busy;
    assign mv_axi_bresp[2]=vec_axi_bresp;
    assign mv_axi_bid[2]=vec_axi_bid;
    assign mv_axi_bvalid[2]=vec_axi_bvalid && wide_mvm && !hc_busy;
    assign hc_axi_arready[3]=attn_axi_arready && hc_busy;
    assign hc_axi_rdata[3]=attn_axi_rdata;
    assign hc_axi_rresp[3]=attn_axi_rresp;
    assign hc_axi_rid[3]=attn_axi_rid;
    assign hc_axi_rlast[3]=attn_axi_rlast;
    assign hc_axi_rvalid[3]=attn_axi_rvalid && hc_busy;
    assign hc_axi_awready[3]=attn_axi_awready && hc_busy;
    assign hc_axi_wready[3]=attn_axi_wready && hc_busy;
    assign hc_axi_bresp[3]=attn_axi_bresp;
    assign hc_axi_bid[3]=attn_axi_bid;
    assign hc_axi_bvalid[3]=attn_axi_bvalid && hc_busy;
    assign mv_axi_arready[3]=attn_axi_arready && wide_mvm && !hc_busy;
    assign mv_axi_rdata[3]=attn_axi_rdata;
    assign mv_axi_rresp[3]=attn_axi_rresp;
    assign mv_axi_rid[3]=attn_axi_rid;
    assign mv_axi_rlast[3]=attn_axi_rlast;
    assign mv_axi_rvalid[3]=attn_axi_rvalid && wide_mvm && !hc_busy;
    assign mv_axi_awready[3]=attn_axi_awready && wide_mvm && !hc_busy;
    assign mv_axi_wready[3]=attn_axi_wready && wide_mvm && !hc_busy;
    assign mv_axi_bresp[3]=attn_axi_bresp;
    assign mv_axi_bid[3]=attn_axi_bid;
    assign mv_axi_bvalid[3]=attn_axi_bvalid && wide_mvm && !hc_busy;
    assign vec_axi_araddr=hc_busy ? hc_axi_araddr[2] : wide_mvm ? mv_axi_araddr[2] : ve_axi_araddr;
    assign vec_axi_arlen=hc_busy ? hc_axi_arlen[2] : wide_mvm ? mv_axi_arlen[2] : ve_axi_arlen;
    assign vec_axi_arsize=hc_busy ? hc_axi_arsize[2] : wide_mvm ? mv_axi_arsize[2] : ve_axi_arsize;
    assign vec_axi_arburst=hc_busy ? hc_axi_arburst[2] : wide_mvm ? mv_axi_arburst[2] : ve_axi_arburst;
    assign vec_axi_arid=hc_busy ? hc_axi_arid[2] : wide_mvm ? mv_axi_arid[2] : ve_axi_arid;
    assign vec_axi_arcache=hc_busy ? hc_axi_arcache[2] : wide_mvm ? mv_axi_arcache[2] : ve_axi_arcache;
    assign vec_axi_arprot=hc_busy ? hc_axi_arprot[2] : wide_mvm ? mv_axi_arprot[2] : ve_axi_arprot;
    assign vec_axi_arlock=hc_busy ? hc_axi_arlock[2] : wide_mvm ? mv_axi_arlock[2] : ve_axi_arlock;
    assign vec_axi_arqos=hc_busy ? hc_axi_arqos[2] : wide_mvm ? mv_axi_arqos[2] : ve_axi_arqos;
    assign vec_axi_arvalid=hc_busy ? hc_axi_arvalid[2] : wide_mvm ? mv_axi_arvalid[2] : ve_axi_arvalid;
    assign hc_axi_arready[2]=vec_axi_arready && hc_busy;
    assign ve_axi_arready=vec_axi_arready && !hc_busy && !wide_mvm;
    assign hc_axi_rdata[2]=vec_axi_rdata;
    assign ve_axi_rdata=vec_axi_rdata;
    assign hc_axi_rresp[2]=vec_axi_rresp;
    assign ve_axi_rresp=vec_axi_rresp;
    assign hc_axi_rid[2]=vec_axi_rid;
    assign ve_axi_rid=vec_axi_rid;
    assign hc_axi_rlast[2]=vec_axi_rlast;
    assign ve_axi_rlast=vec_axi_rlast;
    assign hc_axi_rvalid[2]=vec_axi_rvalid && hc_busy;
    assign ve_axi_rvalid=vec_axi_rvalid && !hc_busy && !wide_mvm;
    assign vec_axi_rready=hc_busy ? hc_axi_rready[2] : wide_mvm ? mv_axi_rready[2] : ve_axi_rready;
    assign vec_axi_awaddr=hc_busy ? hc_axi_awaddr[2] : wide_mvm ? mv_axi_awaddr[2] : ve_axi_awaddr;
    assign vec_axi_awlen=hc_busy ? hc_axi_awlen[2] : wide_mvm ? mv_axi_awlen[2] : ve_axi_awlen;
    assign vec_axi_awsize=hc_busy ? hc_axi_awsize[2] : wide_mvm ? mv_axi_awsize[2] : ve_axi_awsize;
    assign vec_axi_awburst=hc_busy ? hc_axi_awburst[2] : wide_mvm ? mv_axi_awburst[2] : ve_axi_awburst;
    assign vec_axi_awid=hc_busy ? hc_axi_awid[2] : wide_mvm ? mv_axi_awid[2] : ve_axi_awid;
    assign vec_axi_awcache=hc_busy ? hc_axi_awcache[2] : wide_mvm ? mv_axi_awcache[2] : ve_axi_awcache;
    assign vec_axi_awprot=hc_busy ? hc_axi_awprot[2] : wide_mvm ? mv_axi_awprot[2] : ve_axi_awprot;
    assign vec_axi_awlock=hc_busy ? hc_axi_awlock[2] : wide_mvm ? mv_axi_awlock[2] : ve_axi_awlock;
    assign vec_axi_awqos=hc_busy ? hc_axi_awqos[2] : wide_mvm ? mv_axi_awqos[2] : ve_axi_awqos;
    assign vec_axi_awvalid=hc_busy ? hc_axi_awvalid[2] : wide_mvm ? mv_axi_awvalid[2] : ve_axi_awvalid;
    assign hc_axi_awready[2]=vec_axi_awready && hc_busy;
    assign ve_axi_awready=vec_axi_awready && !hc_busy && !wide_mvm;
    assign vec_axi_wdata=hc_busy ? hc_axi_wdata[2] : wide_mvm ? mv_axi_wdata[2] : ve_axi_wdata;
    assign vec_axi_wstrb=hc_busy ? hc_axi_wstrb[2] : wide_mvm ? mv_axi_wstrb[2] : ve_axi_wstrb;
    assign vec_axi_wlast=hc_busy ? hc_axi_wlast[2] : wide_mvm ? mv_axi_wlast[2] : ve_axi_wlast;
    assign vec_axi_wvalid=hc_busy ? hc_axi_wvalid[2] : wide_mvm ? mv_axi_wvalid[2] : ve_axi_wvalid;
    assign hc_axi_wready[2]=vec_axi_wready && hc_busy;
    assign ve_axi_wready=vec_axi_wready && !hc_busy && !wide_mvm;
    assign hc_axi_bresp[2]=vec_axi_bresp;
    assign ve_axi_bresp=vec_axi_bresp;
    assign hc_axi_bid[2]=vec_axi_bid;
    assign ve_axi_bid=vec_axi_bid;
    assign hc_axi_bvalid[2]=vec_axi_bvalid && hc_busy;
    assign ve_axi_bvalid=vec_axi_bvalid && !hc_busy && !wide_mvm;
    assign vec_axi_bready=hc_busy ? hc_axi_bready[2] : wide_mvm ? mv_axi_bready[2] : ve_axi_bready;
    assign bw_arvalid={attn_axi_arvalid,vec_axi_arvalid,mvm_axi_arvalid,m_axi_arvalid};
    assign bw_arready={attn_axi_arready,vec_axi_arready,mvm_axi_arready,m_axi_arready};
    assign bw_rvalid={attn_axi_rvalid,vec_axi_rvalid,mvm_axi_rvalid,m_axi_rvalid};
    assign bw_rready={attn_axi_rready,vec_axi_rready,mvm_axi_rready,m_axi_rready};
    assign bw_rlast={attn_axi_rlast,vec_axi_rlast,mvm_axi_rlast,m_axi_rlast};
    assign bw_wvalid={attn_axi_wvalid,vec_axi_wvalid,mvm_axi_wvalid,m_axi_wvalid};
    assign bw_wready={attn_axi_wready,vec_axi_wready,mvm_axi_wready,m_axi_wready};
    assign ch_axi_araddr[0]='0;
    assign ch_axi_arlen[0]='0;
    assign ch_axi_arsize[0]='0;
    assign ch_axi_arburst[0]='0;
    assign ch_axi_arid[0]='0;
    assign ch_axi_arcache[0]='0;
    assign ch_axi_arprot[0]='0;
    assign ch_axi_arlock[0]='0;
    assign ch_axi_arqos[0]='0;
    assign ch_axi_arvalid[0]='0;
    assign ch_axi_rready[0]='0;
    assign ch_axi_awaddr[0]='0;
    assign ch_axi_awlen[0]='0;
    assign ch_axi_awsize[0]='0;
    assign ch_axi_awburst[0]='0;
    assign ch_axi_awid[0]='0;
    assign ch_axi_awcache[0]='0;
    assign ch_axi_awprot[0]='0;
    assign ch_axi_awlock[0]='0;
    assign ch_axi_awqos[0]='0;
    assign ch_axi_awvalid[0]='0;
    assign ch_axi_wdata[0]='0;
    assign ch_axi_wstrb[0]='0;
    assign ch_axi_wlast[0]='0;
    assign ch_axi_wvalid[0]='0;
    assign ch_axi_bready[0]='0;
    end else begin : channel_ports
    // U55C: channel p is shared by head lane p and matvec lane p, like HP1 above.
    // Vector, attention and the DDR test each keep a named master to themselves
    // (vec_axi, attn_axi, m_axi), so nothing is lent and mvm_axi is unused.
    for(genvar p=0;p<CHANNELS;p++) begin : channel
        assign bw_arvalid[p]=ch_axi_arvalid[p];
        assign bw_arready[p]=ch_axi_arready[p];
        assign bw_rvalid[p]=ch_axi_rvalid[p];
        assign bw_rready[p]=ch_axi_rready[p];
        assign bw_rlast[p]=ch_axi_rlast[p];
        assign bw_wvalid[p]=ch_axi_wvalid[p];
        assign bw_wready[p]=ch_axi_wready[p];
        assign ch_axi_araddr[p]=hc_busy ? hc_axi_araddr[p] : mv_axi_araddr[p];
        assign ch_axi_arlen[p]=hc_busy ? hc_axi_arlen[p] : mv_axi_arlen[p];
        assign ch_axi_arsize[p]=hc_busy ? hc_axi_arsize[p] : mv_axi_arsize[p];
        assign ch_axi_arburst[p]=hc_busy ? hc_axi_arburst[p] : mv_axi_arburst[p];
        assign ch_axi_arid[p]=hc_busy ? hc_axi_arid[p] : mv_axi_arid[p];
        assign ch_axi_arcache[p]=hc_busy ? hc_axi_arcache[p] : mv_axi_arcache[p];
        assign ch_axi_arprot[p]=hc_busy ? hc_axi_arprot[p] : mv_axi_arprot[p];
        assign ch_axi_arlock[p]=hc_busy ? hc_axi_arlock[p] : mv_axi_arlock[p];
        assign ch_axi_arqos[p]=hc_busy ? hc_axi_arqos[p] : mv_axi_arqos[p];
        assign ch_axi_arvalid[p]=hc_busy ? hc_axi_arvalid[p] : mv_axi_arvalid[p];
        assign ch_axi_rready[p]=hc_busy ? hc_axi_rready[p] : mv_axi_rready[p];
        assign ch_axi_awaddr[p]=hc_busy ? hc_axi_awaddr[p] : mv_axi_awaddr[p];
        assign ch_axi_awlen[p]=hc_busy ? hc_axi_awlen[p] : mv_axi_awlen[p];
        assign ch_axi_awsize[p]=hc_busy ? hc_axi_awsize[p] : mv_axi_awsize[p];
        assign ch_axi_awburst[p]=hc_busy ? hc_axi_awburst[p] : mv_axi_awburst[p];
        assign ch_axi_awid[p]=hc_busy ? hc_axi_awid[p] : mv_axi_awid[p];
        assign ch_axi_awcache[p]=hc_busy ? hc_axi_awcache[p] : mv_axi_awcache[p];
        assign ch_axi_awprot[p]=hc_busy ? hc_axi_awprot[p] : mv_axi_awprot[p];
        assign ch_axi_awlock[p]=hc_busy ? hc_axi_awlock[p] : mv_axi_awlock[p];
        assign ch_axi_awqos[p]=hc_busy ? hc_axi_awqos[p] : mv_axi_awqos[p];
        assign ch_axi_awvalid[p]=hc_busy ? hc_axi_awvalid[p] : mv_axi_awvalid[p];
        assign ch_axi_wdata[p]=hc_busy ? hc_axi_wdata[p] : mv_axi_wdata[p];
        assign ch_axi_wstrb[p]=hc_busy ? hc_axi_wstrb[p] : mv_axi_wstrb[p];
        assign ch_axi_wlast[p]=hc_busy ? hc_axi_wlast[p] : mv_axi_wlast[p];
        assign ch_axi_wvalid[p]=hc_busy ? hc_axi_wvalid[p] : mv_axi_wvalid[p];
        assign ch_axi_bready[p]=hc_busy ? hc_axi_bready[p] : mv_axi_bready[p];
        assign hc_axi_arready[p]=ch_axi_arready[p] && hc_busy;
        assign mv_axi_arready[p]=ch_axi_arready[p] && mvm_busy && !hc_busy;
        assign hc_axi_rvalid[p]=ch_axi_rvalid[p] && hc_busy;
        assign mv_axi_rvalid[p]=ch_axi_rvalid[p] && mvm_busy && !hc_busy;
        assign hc_axi_awready[p]=ch_axi_awready[p] && hc_busy;
        assign mv_axi_awready[p]=ch_axi_awready[p] && mvm_busy && !hc_busy;
        assign hc_axi_wready[p]=ch_axi_wready[p] && hc_busy;
        assign mv_axi_wready[p]=ch_axi_wready[p] && mvm_busy && !hc_busy;
        assign hc_axi_bvalid[p]=ch_axi_bvalid[p] && hc_busy;
        assign mv_axi_bvalid[p]=ch_axi_bvalid[p] && mvm_busy && !hc_busy;
        assign hc_axi_rdata[p]=ch_axi_rdata[p];
        assign mv_axi_rdata[p]=ch_axi_rdata[p];
        assign hc_axi_rresp[p]=ch_axi_rresp[p];
        assign mv_axi_rresp[p]=ch_axi_rresp[p];
        assign hc_axi_rid[p]=ch_axi_rid[p];
        assign mv_axi_rid[p]=ch_axi_rid[p];
        assign hc_axi_rlast[p]=ch_axi_rlast[p];
        assign mv_axi_rlast[p]=ch_axi_rlast[p];
        assign hc_axi_bresp[p]=ch_axi_bresp[p];
        assign mv_axi_bresp[p]=ch_axi_bresp[p];
        assign hc_axi_bid[p]=ch_axi_bid[p];
        assign mv_axi_bid[p]=ch_axi_bid[p];
    end
    assign bw_arvalid[BW_PORTS-1:CHANNELS]={attn_axi_arvalid,vec_axi_arvalid};
    assign bw_arready[BW_PORTS-1:CHANNELS]={attn_axi_arready,vec_axi_arready};
    assign bw_rvalid[BW_PORTS-1:CHANNELS]={attn_axi_rvalid,vec_axi_rvalid};
    assign bw_rready[BW_PORTS-1:CHANNELS]={attn_axi_rready,vec_axi_rready};
    assign bw_rlast[BW_PORTS-1:CHANNELS]={attn_axi_rlast,vec_axi_rlast};
    assign bw_wvalid[BW_PORTS-1:CHANNELS]={attn_axi_wvalid,vec_axi_wvalid};
    assign bw_wready[BW_PORTS-1:CHANNELS]={attn_axi_wready,vec_axi_wready};
    assign m_axi_araddr=dd_axi_araddr;
    assign mvm_axi_araddr='0;
    assign vec_axi_araddr=ve_axi_araddr;
    assign attn_axi_araddr=ae_axi_araddr;
    assign m_axi_arlen=dd_axi_arlen;
    assign mvm_axi_arlen='0;
    assign vec_axi_arlen=ve_axi_arlen;
    assign attn_axi_arlen=ae_axi_arlen;
    assign m_axi_arsize=dd_axi_arsize;
    assign mvm_axi_arsize='0;
    assign vec_axi_arsize=ve_axi_arsize;
    assign attn_axi_arsize=ae_axi_arsize;
    assign m_axi_arburst=dd_axi_arburst;
    assign mvm_axi_arburst='0;
    assign vec_axi_arburst=ve_axi_arburst;
    assign attn_axi_arburst=ae_axi_arburst;
    assign m_axi_arid=dd_axi_arid;
    assign mvm_axi_arid='0;
    assign vec_axi_arid=ve_axi_arid;
    assign attn_axi_arid=ae_axi_arid;
    assign m_axi_arcache=dd_axi_arcache;
    assign mvm_axi_arcache='0;
    assign vec_axi_arcache=ve_axi_arcache;
    assign attn_axi_arcache=ae_axi_arcache;
    assign m_axi_arprot=dd_axi_arprot;
    assign mvm_axi_arprot='0;
    assign vec_axi_arprot=ve_axi_arprot;
    assign attn_axi_arprot=ae_axi_arprot;
    assign m_axi_arlock=dd_axi_arlock;
    assign mvm_axi_arlock='0;
    assign vec_axi_arlock=ve_axi_arlock;
    assign attn_axi_arlock=ae_axi_arlock;
    assign m_axi_arqos=dd_axi_arqos;
    assign mvm_axi_arqos='0;
    assign vec_axi_arqos=ve_axi_arqos;
    assign attn_axi_arqos=ae_axi_arqos;
    assign m_axi_arvalid=dd_axi_arvalid;
    assign mvm_axi_arvalid='0;
    assign vec_axi_arvalid=ve_axi_arvalid;
    assign attn_axi_arvalid=ae_axi_arvalid;
    assign m_axi_rready=dd_axi_rready;
    assign mvm_axi_rready='0;
    assign vec_axi_rready=ve_axi_rready;
    assign attn_axi_rready=ae_axi_rready;
    assign m_axi_awaddr=dd_axi_awaddr;
    assign mvm_axi_awaddr='0;
    assign vec_axi_awaddr=ve_axi_awaddr;
    assign attn_axi_awaddr=ae_axi_awaddr;
    assign m_axi_awlen=dd_axi_awlen;
    assign mvm_axi_awlen='0;
    assign vec_axi_awlen=ve_axi_awlen;
    assign attn_axi_awlen=ae_axi_awlen;
    assign m_axi_awsize=dd_axi_awsize;
    assign mvm_axi_awsize='0;
    assign vec_axi_awsize=ve_axi_awsize;
    assign attn_axi_awsize=ae_axi_awsize;
    assign m_axi_awburst=dd_axi_awburst;
    assign mvm_axi_awburst='0;
    assign vec_axi_awburst=ve_axi_awburst;
    assign attn_axi_awburst=ae_axi_awburst;
    assign m_axi_awid=dd_axi_awid;
    assign mvm_axi_awid='0;
    assign vec_axi_awid=ve_axi_awid;
    assign attn_axi_awid=ae_axi_awid;
    assign m_axi_awcache=dd_axi_awcache;
    assign mvm_axi_awcache='0;
    assign vec_axi_awcache=ve_axi_awcache;
    assign attn_axi_awcache=ae_axi_awcache;
    assign m_axi_awprot=dd_axi_awprot;
    assign mvm_axi_awprot='0;
    assign vec_axi_awprot=ve_axi_awprot;
    assign attn_axi_awprot=ae_axi_awprot;
    assign m_axi_awlock=dd_axi_awlock;
    assign mvm_axi_awlock='0;
    assign vec_axi_awlock=ve_axi_awlock;
    assign attn_axi_awlock=ae_axi_awlock;
    assign m_axi_awqos=dd_axi_awqos;
    assign mvm_axi_awqos='0;
    assign vec_axi_awqos=ve_axi_awqos;
    assign attn_axi_awqos=ae_axi_awqos;
    assign m_axi_awvalid=dd_axi_awvalid;
    assign mvm_axi_awvalid='0;
    assign vec_axi_awvalid=ve_axi_awvalid;
    assign attn_axi_awvalid=ae_axi_awvalid;
    assign m_axi_wdata=dd_axi_wdata;
    assign mvm_axi_wdata='0;
    assign vec_axi_wdata=ve_axi_wdata;
    assign attn_axi_wdata=ae_axi_wdata;
    assign m_axi_wstrb=dd_axi_wstrb;
    assign mvm_axi_wstrb='0;
    assign vec_axi_wstrb=ve_axi_wstrb;
    assign attn_axi_wstrb=ae_axi_wstrb;
    assign m_axi_wlast=dd_axi_wlast;
    assign mvm_axi_wlast='0;
    assign vec_axi_wlast=ve_axi_wlast;
    assign attn_axi_wlast=ae_axi_wlast;
    assign m_axi_wvalid=dd_axi_wvalid;
    assign mvm_axi_wvalid='0;
    assign vec_axi_wvalid=ve_axi_wvalid;
    assign attn_axi_wvalid=ae_axi_wvalid;
    assign m_axi_bready=dd_axi_bready;
    assign mvm_axi_bready='0;
    assign vec_axi_bready=ve_axi_bready;
    assign attn_axi_bready=ae_axi_bready;
    assign ve_axi_arready=vec_axi_arready;
    assign ae_axi_arready=attn_axi_arready;
    assign ve_axi_rvalid=vec_axi_rvalid;
    assign ae_axi_rvalid=attn_axi_rvalid;
    assign ve_axi_awready=vec_axi_awready;
    assign ae_axi_awready=attn_axi_awready;
    assign ve_axi_wready=vec_axi_wready;
    assign ae_axi_wready=attn_axi_wready;
    assign ve_axi_bvalid=vec_axi_bvalid;
    assign ae_axi_bvalid=attn_axi_bvalid;
    assign ve_axi_rdata=vec_axi_rdata;
    assign ae_axi_rdata=attn_axi_rdata;
    assign ve_axi_rresp=vec_axi_rresp;
    assign ae_axi_rresp=attn_axi_rresp;
    assign ve_axi_rid=vec_axi_rid;
    assign ae_axi_rid=attn_axi_rid;
    assign ve_axi_rlast=vec_axi_rlast;
    assign ae_axi_rlast=attn_axi_rlast;
    assign ve_axi_bresp=vec_axi_bresp;
    assign ae_axi_bresp=attn_axi_bresp;
    assign ve_axi_bid=vec_axi_bid;
    assign ae_axi_bid=attn_axi_bid;
    end
endmodule
