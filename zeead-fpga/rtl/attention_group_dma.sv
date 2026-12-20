`timescale 1ns / 1ps
// Reserved DDR contiguous query group + shared K/V -> grouped attention -> DDR.
// One reader serializes Q, K, then V. V waits for its first probability so
// blocked value traffic cannot prevent the key reads needed by softmax.
module attention_group_dma #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4, QUERY_LUTRAM=0) (
    input logic clk,resetn,
    input logic cmd_valid,cmd_single,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens,cmd_position,
    input logic [39:0] cmd_q_addr,cmd_k_addr,cmd_v_addr,cmd_y_addr,
    input logic ack,
    output logic busy,done,
    output logic [5:0] errors, // descriptor, core[2:0], AXI read, AXI write
    output logic [31:0] cycles,read_beats,write_beats,read_wait,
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
    localparam integer QUERY_BYTES=256*HEADS;
    initial if(HEADS!=2 && HEADS!=4) $fatal(1,"Grouped DMA supports two or four queries");
    typedef enum logic [3:0] {IDLE,PREPARE,VALIDATE,CHECK,START,Q_READ,K_START,K_READ,V_START,V_READ,DRAIN} state_t;
    state_t state;
    logic single_mode;
    wire [31:0] query_bytes=single_mode ? 32'd256 : 32'(QUERY_BYTES);
    logic [39:0] q_addr,k_addr,v_addr,y_addr;
    logic [12:0] tokens,position;
    logic [31:0] cache_bytes;
    logic rd_ready,rd_done,rd_error,rd_valid,rd_last,rd_take;
    logic wr_ready,wr_done,wr_error,wr_take;
    logic [127:0] rd_data,core_data;
    logic [31:0] rd_beats,rd_wait,wr_beats;
    logic core_ready,core_done,core_q_ready,core_k_ready,core_v_ready,core_valid,core_last;
    logic [2:0] core_errors;
    logic [1:0] core_head;
    logic core_finished,write_finished;
    wire [31:0] new_bytes={11'd0,cmd_tokens,8'd0};
    logic [40:0] q_end,k_end,v_end,y_end;
    logic tokens_ok,position_ok,q_align_ok,k_align_ok,v_align_ok,y_align_ok;
    logic q_range_ok,k_range_ok,v_range_ok,y_range_ok;
    logic y_k_disjoint_ok,y_v_disjoint_ok,y_q_alias_ok;
    wire valid_command=tokens_ok && position_ok && q_align_ok && k_align_ok &&
        v_align_ok && y_align_ok && q_range_ok && k_range_ok && v_range_ok &&
        y_range_ok && y_k_disjoint_ok && y_v_disjoint_ok && y_q_alias_ok;
    wire start_fire=state==START && core_ready && rd_ready && wr_ready;
    wire start_k=state==K_START && rd_ready;
    wire start_v=state==V_START && rd_ready && core_v_ready;
    assign cmd_ready=resetn && state==IDLE;
    assign rd_take=state==Q_READ ? core_q_ready : state==K_READ ? core_k_ready :
                   state==V_READ && core_v_ready;
    attention_group_head #(.HEADS(HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS),.QUERY_LUTRAM(QUERY_LUTRAM)) core (
        .clk(clk),.resetn(resetn),.cmd_single(single_mode),.cmd_valid(start_fire),.cmd_ready(core_ready),
        .cmd_tokens(tokens),.cmd_position(position),
        .ack(ack || state==PREPARE || state==VALIDATE || state==CHECK),
        .busy(),.done(core_done),.errors(core_errors),
        .q_data(rd_data),.k_data(rd_data),.v_data(rd_data),
        .q_valid(rd_valid && state==Q_READ),.q_last(rd_last),.q_ready(core_q_ready),
        .k_valid(rd_valid && state==K_READ),.k_last(rd_last),.k_ready(core_k_ready),
        .v_valid(rd_valid && state==V_READ),.v_last(rd_last),.v_ready(core_v_ready),
        .out_data(core_data),.out_head(core_head),.out_valid(core_valid),.out_last(core_last),.out_ready(wr_take)
    );
    axi_read_stream reader (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire || start_k || start_v),.cmd_ready(rd_ready),
        .cmd_addr(state==START ? q_addr : state==K_START ? k_addr : v_addr),
        .cmd_bytes(state==START ? query_bytes : cache_bytes),.busy(),.done(rd_done),.error(rd_error),
        .data(rd_data),.data_valid(rd_valid),.data_last(rd_last),.data_ready(rd_take),
        .cycles(),.beats(rd_beats),.address_stalls(),.data_stalls(),.memory_wait(rd_wait),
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
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire),.cmd_ready(wr_ready),
        .cmd_addr(y_addr),.cmd_bytes(query_bytes),.busy(),.done(wr_done),.error(wr_error),
        .data(core_data),.data_valid(core_valid),.data_last(core_last && core_head==(single_mode ? 0 : HEADS-1)),.data_ready(wr_take),
        .cycles(),.beats(wr_beats),.address_stalls(),.data_stalls(),.response_wait(),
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
            state<=IDLE; single_mode<=0; busy<=0; done<=0; errors<=0;
            q_addr<=0; k_addr<=0; v_addr<=0; y_addr<=0; tokens<=0; position<=0; cache_bytes<=0;
            q_end<=0; k_end<=0; v_end<=0; y_end<=0;
            tokens_ok<=0; position_ok<=0; q_align_ok<=0; k_align_ok<=0; v_align_ok<=0; y_align_ok<=0;
            q_range_ok<=0; k_range_ok<=0; v_range_ok<=0; y_range_ok<=0;
            y_k_disjoint_ok<=0; y_v_disjoint_ok<=0; y_q_alias_ok<=0;
            core_finished<=0; write_finished<=0; cycles<=0; read_beats<=0; write_beats<=0; read_wait<=0;
        end else begin
            if (ack) done<=0;
            if (cmd_valid && cmd_ready) begin
                single_mode<=cmd_single;
                q_addr<=cmd_q_addr; k_addr<=cmd_k_addr; v_addr<=cmd_v_addr; y_addr<=cmd_y_addr;
                tokens<=cmd_tokens; position<=cmd_position; cache_bytes<=new_bytes;
                done<=0; errors<=0; core_finished<=0; write_finished<=0;
                cycles<=0; read_beats<=0; write_beats<=0; read_wait<=0;
                busy<=1; state<=PREPARE;
            end
            if (busy) begin
                cycles<=cycles+1;
                // Ignore sticky status from the previous command until every
                // child has accepted this command, even if software omitted ACK.
                if (state==Q_READ || state==K_START || state==K_READ ||
                    state==V_START || state==V_READ || state==DRAIN) begin
                    if (core_done) begin core_finished<=1; errors[3:1]<=core_errors; end
                    if (wr_done) begin write_finished<=1; errors[5]<=wr_error; write_beats<=wr_beats; end
                end
                case(state)
                    PREPARE: begin
                        q_end<={1'b0,q_addr}+{9'd0,query_bytes};
                        k_end<={1'b0,k_addr}+{9'd0,cache_bytes};
                        v_end<={1'b0,v_addr}+{9'd0,cache_bytes};
                        y_end<={1'b0,y_addr}+{9'd0,query_bytes};
                        state<=VALIDATE;
                    end
                    VALIDATE: begin
                        tokens_ok<=tokens!=0 && tokens<=4096;
                        position_ok<=position<tokens;
                        q_align_ok<=q_addr[3:0]==0; k_align_ok<=k_addr[3:0]==0;
                        v_align_ok<=v_addr[3:0]==0; y_align_ok<=y_addr[3:0]==0;
                        q_range_ok<={1'b0,q_addr}>=DDR_BASE && q_end<=DDR_LIMIT;
                        k_range_ok<={1'b0,k_addr}>=DDR_BASE && k_end<=DDR_LIMIT;
                        v_range_ok<={1'b0,v_addr}>=DDR_BASE && v_end<=DDR_LIMIT;
                        y_range_ok<={1'b0,y_addr}>=DDR_BASE && y_end<=DDR_LIMIT;
                        // Cached K/V cannot be overwritten. Q permits exact in-place replacement.
                        y_k_disjoint_ok<=y_end<={1'b0,k_addr} || {1'b0,y_addr}>=k_end;
                        y_v_disjoint_ok<=y_end<={1'b0,v_addr} || {1'b0,y_addr}>=v_end;
                        y_q_alias_ok<=y_addr==q_addr || y_end<={1'b0,q_addr} || {1'b0,y_addr}>=q_end;
                        state<=CHECK;
                    end
                    CHECK: if (valid_command) state<=START;
                           else begin
                               busy<=0; done<=1; errors<=1; cycles<=0; state<=IDLE;
                           end
                    START: if (start_fire) state<=Q_READ;
                    Q_READ: if (rd_done) begin
                        errors[4]<=errors[4] || rd_error; read_beats<=rd_beats; read_wait<=rd_wait; state<=K_START;
                    end
                    K_START: if (start_k) state<=K_READ;
                    K_READ: if (rd_done) begin
                        errors[4]<=errors[4] || rd_error; read_beats<=read_beats+rd_beats;
                        read_wait<=read_wait+rd_wait; state<=V_START;
                    end
                    V_START: if (start_v) state<=V_READ;
                    V_READ: if (rd_done) begin
                        errors[4]<=errors[4] || rd_error; read_beats<=read_beats+rd_beats;
                        read_wait<=read_wait+rd_wait; state<=DRAIN;
                    end
                    DRAIN: if ((core_finished || core_done) && (write_finished || wr_done)) begin
                        busy<=0; done<=1; state<=IDLE;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
