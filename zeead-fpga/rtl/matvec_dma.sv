`timescale 1ns / 1ps
// Fetch an int8/int16 vector and row-major ternary matrix from reserved DDR, cache the
// vector, compute int32 row sums, and write them back. The final 128-bit output
// beat is zero-padded. Completion waits for computation and every AXI response.
// Response errors drain normally; reset requires fabric reset/quiescence.
// PREFETCH (U55C; 0 = off, the KV260 build): with EXTERNAL_QUANT, start the
// weight read as soon as the scale is in, while the shared quantizer is still
// broadcasting, into a PREFETCH-beat URAM FIFO. The core takes weights only
// after its activations are cached, so the read runs ahead by up to PREFETCH
// beats and the core then consumes at its own rate.
module matvec_dma #(parameter integer RADIX3=0, EXTERNAL_QUANT=0, parameter string MUL_STYLE="dsp",
                    parameter integer PREFETCH=0) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [39:0] cmd_activation_addr, cmd_weight_addr, cmd_result_addr,
    input logic [15:0] cmd_cols, cmd_rows,
    input logic cmd_int16,
    input logic cmd_bf16_output,
    input logic cmd_bf16_input,
    input logic signed [8:0] cmd_shift,
    input logic [15:0] cmd_weight_scale,
    input logic cmd_scale_from_ddr,
    input logic [39:0] cmd_scale_addr,
    input logic [127:0] external_data,
    input logic external_valid,external_last,
    input logic signed [8:0] external_shift,
    input logic [2:0] external_errors,
    output logic external_ready,
    input logic ack,
    output logic busy, done,
    output logic [8:0] errors, // invalid command, AXI read/write, core[3:0], scaling, quantization
    output logic [31:0] cycles, read_beats, write_beats, read_wait, compute_stalls,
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
    import bitnet_model_pkg::*;
    typedef enum logic [3:0] {IDLE, SCALE_START, SCALE_READ, START, ACTIVATIONS, QUANTIZE, WEIGHT_START, WEIGHTS, DRAIN, PREPARE, SPANS, ENDS, VALIDATE, CHECK} state_t;
    state_t state;
    logic [39:0] activation_addr, weight_addr, result_addr, scale_addr;
    logic [15:0] columns, rows;
    logic int16_mode;
    logic bf16_output,scale_from_ddr;
    logic [31:0] weight_stride;
    logic bf16_input;
    logic signed [8:0] shift;
    logic [15:0] weight_scale;
    logic [31:0] activation_bytes;
    logic [31:0] weight_bytes, result_bytes;
    logic rd_ready, rd_done, rd_error, wr_ready, wr_done, wr_error;
    logic [127:0] rd_data, packed_results;
    logic rd_valid, rd_take, rd_last, packed_valid, packed_last, wr_take;
    // Registered weight occupancy breaks the reader's ready path through the
    // core and decoder. Both slots carry the AXI last marker with the beat.
    logic [128:0] weight_fifo[0:1];
    logic [1:0] weight_fifo_count;
    logic weight_fifo_read, weight_fifo_write;
    logic weight_fifo_push, weight_fifo_pop, weight_buffer_valid, weight_buffer_last;
    logic [127:0] weight_buffer_data;
    logic [128:0] result_fifo[0:1];
    logic [1:0] result_fifo_count;
    logic result_fifo_read, result_fifo_write, writer_take;
    logic [127:0] writer_data;
    logic writer_valid, writer_last;
    logic fifo_push, fifo_pop;
    logic [31:0] rd_beats, rd_wait, wr_beats;
    logic core_ready, core_done, core_busy, activation_ready, weight_ready;
    logic [3:0] core_errors;
    logic signed [31:0] result_data;
    logic result_valid, result_last, result_ready;
    // The core sees only registered occupancy. A full FIFO may incur one
    // recovery bubble when its consumer pops, but steady occupancy one
    // permits simultaneous push/pop and one result every cycle.
    logic [32:0] core_result_fifo[0:1];
    logic [1:0] core_result_count;
    logic core_result_read,core_result_write;
    logic core_result_push,core_result_pop,buffered_valid,buffered_last;
    logic signed [31:0] buffered_data;
    logic consumer_ready;
    logic [2:0] pack_count;
    logic scale_ready, scaled_valid, scaled_last, scaled_error, pack_ready;
    logic [15:0] scaled_data;
    logic quant_ready,quant_done,quant_input_ready,quant_valid,quant_last,quant_finished;
    logic [2:0] quant_errors;
    logic [127:0] quant_data;
    logic signed [8:0] quant_shift;
    wire selected_valid=bf16_output ? scaled_valid : buffered_valid;
    wire selected_last=bf16_output ? scaled_last : buffered_last;
    logic core_finished, write_finished;
    // Valid DMA widths are multiples of 64: ceil(cols/80)=ceil(4*(cols/64)/5).
    // Narrow the divider and exclude low bits already rejected by validation.
    wire [12:0] radix3_groups = ({1'b0,columns[15:6],2'b00}+13'd4)/13'd5;
    wire [31:0] new_stride = RADIX3 ? (32'(radix3_groups)<<4) : (32'(columns)>>2);
    wire [31:0] new_result_bytes = (bf16_output ? ((32'(rows)+7)>>3) : ((32'(rows)+3)>>2)) << 4;
    wire [31:0] new_activation_bytes = {16'd0,columns} << (int16_mode || bf16_input);
    logic [40:0] activation_end,weight_end,result_end,scale_end;
    logic columns_ok,rows_ok,activation_align_ok,weight_align_ok,result_align_ok;
    logic activation_range_ok,weight_range_ok,result_range_ok;
    logic activation_disjoint_ok,weight_disjoint_ok;
    logic scale_mode_ok,scale_align_ok,scale_range_ok,scale_disjoint_ok;
    wire valid_command=columns_ok && rows_ok && activation_align_ok && weight_align_ok &&
        result_align_ok && activation_range_ok && weight_range_ok && result_range_ok &&
        activation_disjoint_ok && weight_disjoint_ok && scale_mode_ok && scale_align_ok &&
        scale_range_ok && scale_disjoint_ok;
    wire children_started=state==ACTIVATIONS || state==QUANTIZE || state==WEIGHT_START ||
        state==WEIGHTS || state==DRAIN;
    wire start_fire = state == START && rd_ready && wr_ready && core_ready && (!bf16_input || quant_ready);
    wire weight_start = state == WEIGHT_START && rd_ready;
    // Prefetch: the weight read starts in QUANTIZE (the reader is idle there).
    logic weights_issued, weights_read_done, deep_in_ready, deep_out_valid, deep_empty;
    logic [128:0] deep_out;
    wire prefetch_start = PREFETCH!=0 && EXTERNAL_QUANT!=0 && state == QUANTIZE && bf16_input &&
                          !weights_issued && rd_ready;
    wire weights_live = state == WEIGHTS || (PREFETCH!=0 && state == QUANTIZE && weights_issued);
    wire scale_start = state == SCALE_START && rd_ready;
    assign cmd_ready = resetn && !busy;
    if (PREFETCH==0) begin : two_entry_weights
    assign rd_take = state == SCALE_READ || (state == ACTIVATIONS ?
                    (bf16_input ? quant_input_ready : activation_ready) : state == WEIGHTS && weight_fifo_count != 2);
    assign weight_buffer_valid = resetn && weight_fifo_count != 0 && (state == WEIGHTS || state == DRAIN);
    assign {weight_buffer_last,weight_buffer_data} = weight_fifo[weight_fifo_read];
    assign weight_fifo_push = state == WEIGHTS && rd_valid && rd_take;
    assign weight_fifo_pop = weight_buffer_valid && weight_ready;
    assign deep_in_ready = 0; assign deep_out_valid = 0; assign deep_out = 0; assign deep_empty = 1;
    end else begin : prefetched_weights
    assign rd_take = state == SCALE_READ || (state == ACTIVATIONS ?
                    (bf16_input ? quant_input_ready : activation_ready) : weights_live && deep_in_ready);
    assign weight_buffer_valid = resetn && deep_out_valid && (state == WEIGHTS || state == DRAIN || state == QUANTIZE);
    assign {weight_buffer_last,weight_buffer_data} = deep_out;
    assign weight_fifo_push = 0;
    assign weight_fifo_pop = 0;
    stream_fifo #(.W(129),.DEPTH(PREFETCH)) weights (
        .clk(clk),.resetn(resetn),.clear(cmd_valid && cmd_ready),
        .in_data({rd_last,rd_data}),.in_valid(weights_live && rd_valid),.in_ready(deep_in_ready),
        .out_data(deep_out),.out_valid(deep_out_valid),.out_ready(weight_ready && weight_buffer_valid),
        .empty(deep_empty));
    end
    always_ff @(posedge clk) begin
        if (!resetn || (cmd_valid && cmd_ready)) begin
            weight_fifo_count <= 0;
            weight_fifo_read <= 0;
            weight_fifo_write <= 0;
        end else begin
            if (weight_fifo_push) begin
                weight_fifo[weight_fifo_write] <= {rd_last,rd_data};
                weight_fifo_write <= !weight_fifo_write;
            end
            if (weight_fifo_pop) weight_fifo_read <= !weight_fifo_read;
            case ({weight_fifo_push,weight_fifo_pop})
                2'b10: weight_fifo_count <= weight_fifo_count + 1'b1;
                2'b01: weight_fifo_count <= weight_fifo_count - 1'b1;
                default: ;
            endcase
        end
    end
    // The packer's ready path ends at registered FIFO occupancy, regardless of
    // AXI write readiness. The second slot absorbs a stalled writer.
    assign wr_take = resetn && result_fifo_count != 2;
    assign writer_valid = result_fifo_count != 0;
    assign {writer_last,writer_data} = result_fifo[result_fifo_read];
    assign fifo_push = packed_valid && wr_take;
    assign fifo_pop = writer_valid && writer_take;
    assign pack_ready = !packed_valid || wr_take;
    assign result_ready = resetn && core_result_count != 2;
    assign buffered_valid = resetn && core_result_count != 0;
    assign {buffered_last,buffered_data} = core_result_fifo[core_result_read];
    assign consumer_ready = bf16_output ? scale_ready : pack_ready;
    assign core_result_push = result_valid && result_ready;
    assign core_result_pop = buffered_valid && consumer_ready;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            core_result_count <= 0;
            core_result_read <= 0;
            core_result_write <= 0;
        end else begin
            if (core_result_push) begin
                core_result_fifo[core_result_write] <= {result_last,result_data};
                core_result_write <= !core_result_write;
            end
            if (core_result_pop) core_result_read <= !core_result_read;
            case ({core_result_push,core_result_pop})
                2'b10: core_result_count <= core_result_count + 1'b1;
                2'b01: core_result_count <= core_result_count - 1'b1;
                default: ;
            endcase
        end
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            result_fifo_count <= 0;
            result_fifo_read <= 0;
            result_fifo_write <= 0;
        end else begin
            if (fifo_push) begin
                result_fifo[result_fifo_write] <= {packed_last,packed_results};
                result_fifo_write <= !result_fifo_write;
            end
            if (fifo_pop) result_fifo_read <= !result_fifo_read;
            case ({fifo_push,fifo_pop})
                2'b10: result_fifo_count <= result_fifo_count + 1'b1;
                2'b01: result_fifo_count <= result_fifo_count - 1'b1;
                default: ;
            endcase
        end
    end

    bf16_projection_scale scaler (
        .clk(clk),.resetn(resetn),.in_valid(buffered_valid && bf16_output),.in_ready(scale_ready),
        .in_sum(buffered_data),.in_shift(bf16_input ? quant_shift : shift),.in_weight_scale(weight_scale),.in_last(buffered_last),.in_error(1'b0),
        .out_valid(scaled_valid),.out_ready(bf16_output && pack_ready),.out_value(scaled_data),
        .out_last(scaled_last),.out_error(scaled_error)
    );

    assign external_ready=EXTERNAL_QUANT && resetn && bf16_input && state==QUANTIZE && activation_ready;
    if(EXTERNAL_QUANT) begin : external_quantization
        assign quant_ready=1'b1;
        assign quant_input_ready=1'b0;
        assign quant_data=external_data;
        assign quant_valid=external_valid && state==QUANTIZE && bf16_input;
        assign quant_last=external_last;
        assign quant_shift=external_shift;
        assign quant_errors=external_errors;
        assign quant_done=external_valid && external_ready && external_last;
    end else begin : local_quantization
    bf16_quantizer #(.MAX_COLS(FFN_DIM)) quantizer (
        .clk(clk),.resetn(resetn),.cmd_valid(start_fire && bf16_input),.cmd_ready(quant_ready),.cmd_cols(columns),
        .busy(),.done(quant_done),.errors(quant_errors),.in_data(rd_data),
        .in_valid(rd_valid && state==ACTIVATIONS && bf16_input),.in_ready(quant_input_ready),.in_last(rd_last),
        .out_data(quant_data),.out_valid(quant_valid),.out_ready(bf16_input && activation_ready),
        .out_last(quant_last),.out_shift(quant_shift)
    );

    end

    if (RADIX3) begin : radix3_path
    radix3_matvec #(.MAX_COLS(FFN_DIM), .MAX_ROWS(FFN_DIM), .MUL_STYLE(MUL_STYLE)) core (
        .clk(clk), .resetn(resetn), .cmd_valid(start_fire), .cmd_ready(core_ready),
        .cmd_cols(columns), .cmd_rows(rows), .cmd_int16(int16_mode || bf16_input), .busy(core_busy), .done(core_done), .errors(core_errors),
        .activation_data(bf16_input ? quant_data : rd_data), .activation_valid(bf16_input ? quant_valid : rd_valid && state == ACTIVATIONS),
        .activation_last(bf16_input ? quant_last : rd_last), .activation_ready(activation_ready),
        .weight_data(weight_buffer_data), .weight_valid(weight_buffer_valid),
        .weight_last(weight_buffer_last), .weight_ready(weight_ready),
        .result_data(result_data), .result_valid(result_valid), .result_last(result_last), .result_ready(result_ready)
    );
    end else begin : baseline_path
    ternary_matvec #(.MAX_COLS(FFN_DIM), .MAX_ROWS(FFN_DIM), .MUL_STYLE(MUL_STYLE)) core (
        .clk(clk), .resetn(resetn), .cmd_valid(start_fire), .cmd_ready(core_ready),
        .cmd_cols(columns), .cmd_rows(rows), .cmd_int16(int16_mode || bf16_input), .busy(core_busy), .done(core_done), .errors(core_errors),
        .activation_data(bf16_input ? quant_data : rd_data), .activation_valid(bf16_input ? quant_valid : rd_valid && state == ACTIVATIONS),
        .activation_last(bf16_input ? quant_last : rd_last), .activation_ready(activation_ready),
        .weight_data(weight_buffer_data), .weight_valid(weight_buffer_valid),
        .weight_last(weight_buffer_last), .weight_ready(weight_ready),
        .result_data(result_data), .result_valid(result_valid), .result_last(result_last), .result_ready(result_ready)
    );
    end
    // Production-pattern probe measured higher payload bandwidth at 64 beats.
    axi_read_stream #(.BURST_BEATS(64)) reader (
        .clk(clk), .resetn(resetn), .cmd_valid((start_fire && !(EXTERNAL_QUANT && bf16_input)) || weight_start || scale_start || prefetch_start), .cmd_ready(rd_ready),
        .cmd_addr(state == SCALE_START ? scale_addr : state == START ? activation_addr : weight_addr),
        .cmd_bytes(state == SCALE_START ? 32'd16 : state == START ? activation_bytes : weight_bytes),
        .busy(), .done(rd_done), .error(rd_error),
        .data(rd_data), .data_valid(rd_valid), .data_ready(rd_take), .data_last(rd_last),
        .cycles(), .beats(rd_beats), .address_stalls(), .data_stalls(), .memory_wait(rd_wait),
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
        .clk(clk), .resetn(resetn), .cmd_valid(start_fire), .cmd_ready(wr_ready),
        .cmd_addr(result_addr), .cmd_bytes(result_bytes), .busy(), .done(wr_done), .error(wr_error),
        .data(writer_data), .data_valid(writer_valid), .data_ready(writer_take), .data_last(writer_last),
        .cycles(), .beats(wr_beats), .address_stalls(), .data_stalls(), .response_wait(),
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
            state <= IDLE; busy <= 0; done <= 0; errors <= 0;
            activation_addr <= 0; weight_addr <= 0; result_addr <= 0; scale_addr<=0;
            columns <= 0; rows <= 0; weight_bytes <= 0; result_bytes <= 0; activation_bytes <= 0; int16_mode <= 0;
            bf16_output <= 0; shift <= 0; weight_scale <= 0;
            bf16_input <= 0; quant_finished <= 0; weights_issued <= 0; weights_read_done <= 0;
            cycles <= 0; read_beats <= 0; write_beats <= 0; read_wait <= 0; compute_stalls <= 0;
            packed_results <= 0; packed_valid <= 0; packed_last <= 0; pack_count <= 0;
            core_finished <= 0; write_finished <= 0;
            columns_ok<=0; rows_ok<=0; activation_align_ok<=0; weight_align_ok<=0; result_align_ok<=0;
            activation_range_ok<=0; weight_range_ok<=0; result_range_ok<=0;
            activation_disjoint_ok<=0; weight_disjoint_ok<=0;
            scale_mode_ok<=0; scale_align_ok<=0; scale_range_ok<=0; scale_disjoint_ok<=0;
        end else begin
            if (ack) done <= 0;
            if (cmd_valid && cmd_ready) begin
                activation_addr <= cmd_activation_addr; weight_addr <= cmd_weight_addr; result_addr <= cmd_result_addr;
                scale_addr<=cmd_scale_addr;
                columns <= cmd_cols; rows <= cmd_rows; int16_mode <= cmd_int16;
                scale_from_ddr<=cmd_scale_from_ddr;
                bf16_output <= cmd_bf16_output; shift <= cmd_shift; weight_scale <= cmd_weight_scale;
                bf16_input <= cmd_bf16_input; quant_finished <= 0; weights_issued <= 0; weights_read_done <= 0;
                done <= 0; errors <= 0; core_finished <= 0; write_finished <= 0;
                cycles <= 0; read_beats <= 0; write_beats <= 0; read_wait <= 0; compute_stalls <= 0;
                state<=PREPARE; busy<=1;
            end
            if (packed_valid && wr_take) packed_valid <= 0;
            if (selected_valid && pack_ready) begin
                if (bf16_output) begin
                    if (pack_count == 0) packed_results <= {112'd0,scaled_data};
                    else packed_results[pack_count*16 +: 16] <= scaled_data;
                end else begin
                    if (pack_count == 0) packed_results <= {96'd0,buffered_data};
                    else packed_results[pack_count[1:0]*32 +: 32] <= buffered_data;
                end
                if (pack_count == (bf16_output ? 7 : 3) || selected_last) begin
                    packed_valid <= 1; packed_last <= selected_last; pack_count <= 0;
                end else pack_count <= pack_count + 1;
            end
            if (busy) begin
                cycles <= cycles + 1;
                if ((state==ACTIVATIONS || state==QUANTIZE) && quant_done) begin
                    quant_finished <= 1; errors[8] <= |quant_errors;
                end
                if (bf16_output && scaled_valid && pack_ready && scaled_error) errors[7] <= 1;
                // Count core-side weight backpressure after the AXI handoff.
                if (weight_buffer_valid && !weight_ready) compute_stalls <= compute_stalls + 1;
                if (children_started && core_done) begin core_finished <= 1; errors[6:3] <= core_errors; end
                if (children_started && wr_done) begin write_finished <= 1; errors[2] <= wr_error; write_beats <= wr_beats; end
                case (state)
                    PREPARE: begin
                        weight_stride<=new_stride; result_bytes<=new_result_bytes;
                        activation_bytes<=new_activation_bytes; state<=SPANS;
                    end
                    SPANS: begin weight_bytes<=weight_stride*32'(rows); state<=ENDS; end
                    ENDS: begin
                        activation_end<={1'b0,activation_addr}+41'(activation_bytes);
                        weight_end<={1'b0,weight_addr}+41'(weight_bytes);
                        result_end<={1'b0,result_addr}+41'(result_bytes);
                        scale_end<={1'b0,scale_addr}+41'd16;
                        state<=VALIDATE;
                    end
                    VALIDATE: begin
                        columns_ok<=columns!=0 && columns<=FFN_DIM && columns[5:0]==0;
                        rows_ok<=rows!=0 && rows<=FFN_DIM;
                        activation_align_ok<=activation_addr[3:0]==0;
                        weight_align_ok<=weight_addr[3:0]==0;
                        result_align_ok<=result_addr[3:0]==0;
                        activation_range_ok<={1'b0,activation_addr}>=DDR_BASE && activation_end<=DDR_LIMIT;
                        weight_range_ok<={1'b0,weight_addr}>=DDR_BASE && weight_end<=DDR_LIMIT;
                        result_range_ok<={1'b0,result_addr}>=DDR_BASE && result_end<=DDR_LIMIT;
                        activation_disjoint_ok<=result_end<={1'b0,activation_addr} || {1'b0,result_addr}>=activation_end;
                        weight_disjoint_ok<=result_end<={1'b0,weight_addr} || {1'b0,result_addr}>=weight_end;
                        scale_mode_ok<=!scale_from_ddr || bf16_output;
                        scale_align_ok<=!scale_from_ddr || scale_addr[3:0]==0;
                        scale_range_ok<=!scale_from_ddr || ({1'b0,scale_addr}>=DDR_BASE &&
                                         scale_end<=DDR_BASE+MODEL_BYTES);
                        scale_disjoint_ok<=!scale_from_ddr || (result_end<={1'b0,scale_addr} ||
                                            {1'b0,result_addr}>=scale_end);
                        state<=CHECK;
                    end
                    CHECK: begin
                        if(valid_command) state<=scale_from_ddr ? SCALE_START : START;
                        else begin done<=1; errors<=1; busy<=0; state<=IDLE; end
                    end
                    SCALE_START: if(scale_start) state<=SCALE_READ;
                    SCALE_READ: begin
                        if(rd_valid && rd_take) weight_scale<=rd_data[15:0];
                        if(rd_done) begin
                            read_beats<=rd_beats; read_wait<=rd_wait;
                            if(rd_error) begin
                                // Only the scalar read is outstanding. Drain it,
                                // then fail before starting any output writes.
                                errors[1]<=1; busy<=0; done<=1; state<=IDLE;
                            end else state<=START;
                        end
                    end
                    START: if (start_fire) state <= EXTERNAL_QUANT && bf16_input ? QUANTIZE : ACTIVATIONS;
                    ACTIVATIONS: if (rd_done) begin
                        errors[1] <= errors[1] || rd_error;
                        read_beats <= read_beats+rd_beats; read_wait <= read_wait+rd_wait; state <= bf16_input ? QUANTIZE : WEIGHT_START;
                    end
                    QUANTIZE: begin
                        if (prefetch_start) weights_issued <= 1;
                        // A prefetched read can finish before the broadcast does.
                        if (PREFETCH!=0 && weights_issued && rd_done) begin
                            weights_read_done <= 1; errors[1] <= errors[1] || rd_error;
                            read_beats <= read_beats + rd_beats; read_wait <= read_wait + rd_wait;
                        end
                        if (quant_finished || quant_done)
                            state <= PREFETCH!=0 && (weights_issued || prefetch_start) ? WEIGHTS : WEIGHT_START;
                    end
                    WEIGHT_START: if (weight_start) state <= WEIGHTS;
                    WEIGHTS: if (rd_done) begin
                        errors[1] <= errors[1] || rd_error;
                        read_beats <= read_beats + rd_beats; read_wait <= read_wait + rd_wait; state <= DRAIN;
                    end else if (PREFETCH!=0 && weights_read_done) state <= DRAIN;
                    DRAIN: if ((PREFETCH!=0 ? deep_empty : weight_fifo_count == 0) && (core_finished || core_done) && (write_finished || wr_done)) begin
                        busy <= 0; done <= 1; state <= IDLE;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
