`timescale 1ns / 1ps
// Resident BF16 LM head: cache hidden input, read contiguous vocabulary rows,
// optionally capture packed logits, and complete only after all AXI responses.
// Per-channel table (CHANNEL_STRIDE!=0): channel c holds rows
// [c*CHANNEL_ROWS, (c+1)*CHANNEL_ROWS) at CHANNEL_TABLE+c*CHANNEL_STRIDE
// (tools/pack_model.py --channels). Lane LANE reads from its own channel when
// every row of its command lies in that slice, and from the contiguous table
// otherwise, so any command stays correct.
module lm_head_dma #(parameter integer LANE=0, CHANNEL_ROWS=0,
                     parameter logic [39:0] CHANNEL_TABLE=0, CHANNEL_STRIDE=0) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_hidden_addr, cmd_logits_addr,
    input logic [31:0] cmd_first_row, cmd_rows,
    input logic cmd_capture,
    input logic ack,
    output logic busy, done,
    output logic [3:0] errors, // descriptor, read, write, engine
    output logic [2:0] engine_errors,
    output logic [31:0] selected_token, completed_rows, cycles, read_beats, write_beats,
    output logic [15:0] selected_logit,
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
    output logic m_axi_bready
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::VOCAB_SIZE;
    import bitnet_layer_pkg::EMBEDDING_OFFSET;
    typedef enum logic [3:0] {IDLE,DESC_PREP,DESC_VALIDATE,HEAD_START,WRITE_START,HIDDEN_START,HIDDEN_READ,
                              WEIGHT_START,WEIGHT_READ,FINISH} state_t;
    state_t state;
    logic [39:0] hidden_addr, logits_addr, weight_addr;
    logic [31:0] first_row, rows, weight_bytes, logits_bytes;
    logic [32:0] row_end;
    logic [40:0] hidden_end, logits_end;
    logic capture, writer_started;
    logic rd_ready,rd_done,rd_error,rd_valid,rd_last,rd_take;
    logic [127:0] rd_data;
    logic wr_ready,wr_done,wr_error,wr_take;
    logic head_ready,head_done,hready,wready,lvalid,llast,ltake;
    logic [2:0] head_errors;
    logic [31:0] head_token,head_rows;
    logic [15:0] head_best,ldata;
    logic [127:0] pack,packed_data;
    logic [2:0] pack_count;
    logic packed_valid,packed_last;
    wire [33:0] capture_bytes=(({2'b0,rows}+34'd7)>>3)<<4;
    wire descriptor_ok=rows!=0 && first_row<VOCAB_SIZE && row_end<=VOCAB_SIZE &&
        hidden_addr[3:0]==0 && {1'b0,hidden_addr}>=SCRATCH_BASE &&
        hidden_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        (!capture || (logits_addr[3:0]==0 && {1'b0,logits_addr}>=SCRATCH_BASE &&
                          logits_end<=SCRATCH_BASE+SCRATCH_BYTES));
    wire head_active=state==WRITE_START || state==HIDDEN_START || state==HIDDEN_READ ||
                     state==WEIGHT_START || state==WEIGHT_READ || state==FINISH;
    wire [127:0] appended=pack | (128'(ldata) << {pack_count,4'b0});
    assign cmd_ready=resetn && !busy;
    assign rd_take=state==HIDDEN_READ ? hready : state==WEIGHT_READ && wready;
    assign ltake=!capture || !packed_valid || wr_take;

    lm_head_engine head (
        .clk(clk),.resetn(resetn),.cmd_valid(state==HEAD_START),.cmd_ready(head_ready),
        .cmd_first_row(first_row),.cmd_rows(rows),.ack(1'b0),.busy(),.done(head_done),
        .errors(head_errors),.selected_token(head_token),.selected_logit(head_best),.completed_rows(head_rows),
        .hidden_data(rd_data),.hidden_valid(rd_valid && state==HIDDEN_READ),
        .hidden_last(rd_last),.hidden_ready(hready),
        .weight_data(rd_data),.weight_valid(rd_valid && state==WEIGHT_READ),
        .weight_last(rd_last),.weight_ready(wready),
        .logit_data(ldata),.logit_index(),.logit_valid(lvalid),.logit_last(llast),.logit_ready(ltake)
    );
    axi_read_stream #(.BURST_BEATS(64)) reader (
        .clk(clk),.resetn(resetn),.cmd_valid(state==HIDDEN_START || state==WEIGHT_START),.cmd_ready(rd_ready),
        .cmd_addr(state==HIDDEN_START ? hidden_addr : weight_addr),
        .cmd_bytes(state==HIDDEN_START ? 32'd5120 : weight_bytes),
        .busy(),.done(rd_done),.error(rd_error),
        .data(rd_data),.data_valid(rd_valid),.data_ready(rd_take),.data_last(rd_last),
        .cycles(),.beats(),.address_stalls(),.data_stalls(),.memory_wait(),
        .m_axi_araddr(m_axi_araddr),
        .m_axi_arlen(m_axi_arlen),
        .m_axi_arsize(m_axi_arsize),
        .m_axi_arburst(m_axi_arburst),
        .m_axi_arid(m_axi_arid),
        .m_axi_arcache(m_axi_arcache),
        .m_axi_arprot(m_axi_arprot),
        .m_axi_arlock(m_axi_arlock),
        .m_axi_arqos(m_axi_arqos),
        .m_axi_arvalid(m_axi_arvalid),
        .m_axi_arready(m_axi_arready),
        .m_axi_rdata(m_axi_rdata),
        .m_axi_rresp(m_axi_rresp),
        .m_axi_rid(m_axi_rid),
        .m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid(m_axi_rvalid),
        .m_axi_rready(m_axi_rready)
    );
    axi_write_stream writer (
        .clk(clk),.resetn(resetn),.cmd_valid(state==WRITE_START),.cmd_ready(wr_ready),
        .cmd_addr(logits_addr),.cmd_bytes(logits_bytes),.busy(),.done(wr_done),.error(wr_error),
        .data(packed_data),.data_valid(packed_valid),.data_ready(wr_take),.data_last(packed_last),
        .cycles(),.beats(),.address_stalls(),.data_stalls(),.response_wait(),
        .m_axi_awaddr(m_axi_awaddr),
        .m_axi_awlen(m_axi_awlen),
        .m_axi_awsize(m_axi_awsize),
        .m_axi_awburst(m_axi_awburst),
        .m_axi_awid(m_axi_awid),
        .m_axi_awcache(m_axi_awcache),
        .m_axi_awprot(m_axi_awprot),
        .m_axi_awlock(m_axi_awlock),
        .m_axi_awqos(m_axi_awqos),
        .m_axi_awvalid(m_axi_awvalid),
        .m_axi_awready(m_axi_awready),
        .m_axi_wdata(m_axi_wdata),
        .m_axi_wstrb(m_axi_wstrb),
        .m_axi_wlast(m_axi_wlast),
        .m_axi_wvalid(m_axi_wvalid),
        .m_axi_wready(m_axi_wready),
        .m_axi_bresp(m_axi_bresp),
        .m_axi_bid(m_axi_bid),
        .m_axi_bvalid(m_axi_bvalid),
        .m_axi_bready(m_axi_bready)
    );

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; engine_errors<=0;
            selected_token<=32'hffffffff; selected_logit<=0; completed_rows<=0;
            cycles<=0; read_beats<=0; write_beats<=0;
            hidden_addr<=0; logits_addr<=0; weight_addr<=0; first_row<=0; rows<=0;
            row_end<=0; hidden_end<=0; logits_end<=0;
            weight_bytes<=0; logits_bytes<=0; capture<=0; writer_started<=0;
            pack<=0; pack_count<=0; packed_data<=0; packed_valid<=0; packed_last<=0;
        end else if (cmd_valid && cmd_ready) begin
            done<=0; errors<=0; engine_errors<=0; selected_token<=32'hffffffff;
            selected_logit<=0; completed_rows<=0; cycles<=0; read_beats<=0; write_beats<=0;
            hidden_addr<=cmd_hidden_addr; logits_addr<=cmd_logits_addr;
            first_row<=cmd_first_row; rows<=cmd_rows; capture<=cmd_capture;
            writer_started<=0; pack<=0; pack_count<=0; packed_valid<=0; packed_last<=0;
            busy<=1; state<=DESC_PREP;
        end else if (busy) begin
            cycles<=cycles+1;
            if (rd_valid && rd_take) read_beats<=read_beats+1;
            if (packed_valid && wr_take) begin packed_valid<=0; write_beats<=write_beats+1; end
            if (state==HIDDEN_READ || state==WEIGHT_READ || state==FINISH)
                if (rd_error) errors[1]<=1;
            if (writer_started && wr_error) errors[2]<=1;
            if (head_active && head_errors!=0) begin errors[3]<=1; engine_errors<=head_errors; end
            if (head_active && capture && lvalid && ltake) begin
                if (pack_count==7 || llast) begin
                    packed_data<=appended; packed_valid<=1; packed_last<=llast;
                    pack<=0; pack_count<=0;
                end else begin pack<=appended; pack_count<=pack_count+1; end
            end
            case (state)
                DESC_PREP: begin
                    row_end<={1'b0,first_row}+{1'b0,rows};
                    hidden_end<={1'b0,hidden_addr}+41'd5120;
                    logits_end<={1'b0,logits_addr}+{7'd0,capture_bytes};
                    weight_addr<=40'(DDR_BASE+EMBEDDING_OFFSET+41'(first_row)*41'd5120);
                    weight_bytes<=rows*32'd5120; logits_bytes<=32'(capture_bytes);
                    state<=DESC_VALIDATE;
                end
                DESC_VALIDATE: begin
                    if (CHANNEL_STRIDE!=0 && first_row>=32'(LANE*CHANNEL_ROWS) &&
                        row_end<=33'((LANE+1)*CHANNEL_ROWS))
                        weight_addr<=40'(41'(CHANNEL_TABLE)+41'(LANE)*41'(CHANNEL_STRIDE)+
                                         41'(first_row-32'(LANE*CHANNEL_ROWS))*41'd5120);
                    if (descriptor_ok) state<=HEAD_START;
                    else begin errors<=1; busy<=0; done<=1; state<=IDLE; end
                end
                HEAD_START: if (head_ready) state<=capture ? WRITE_START : HIDDEN_START;
                WRITE_START: if (wr_ready) begin writer_started<=1; state<=HIDDEN_START; end
                HIDDEN_START: if (rd_ready) state<=HIDDEN_READ;
                HIDDEN_READ: if (rd_done) state<=WEIGHT_START;
                WEIGHT_START: if (rd_ready) state<=WEIGHT_READ;
                WEIGHT_READ: if (rd_done) state<=FINISH;
                FINISH: if (head_done && (!capture || wr_done)) begin
                    completed_rows<=head_rows;
                    if (errors==0 && !rd_error && (!capture || !wr_error) && head_errors==0) begin
                        selected_token<=head_token; selected_logit<=head_best;
                    end
                    busy<=0; done<=1; state<=IDLE;
                end
                default: ;
            endcase
        end else if (ack) done<=0;
    end
endmodule
