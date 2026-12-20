`timescale 1ns / 1ps
// One resident BitNet decoder layer. The parent grants exclusive ownership of
// vector, matvec and attention engines until completion (including clear).
// No external engine command/ACK may interleave. Reset includes engines/AXI.
// CHANNEL_STRIDE!=0 (per-channel builds, BITNET_CHANNEL_IMAGES): projections name
// channel 0's copy of each matrix in the per-channel images at CHANNEL_BASE, and
// the matvec partition controller sends lane i to channel i. Scales and norms
// stay in the contiguous image.
module layer_controller #(parameter integer GROUP_HEADS=1,
                          parameter logic [39:0] CHANNEL_BASE=0, CHANNEL_STRIDE=0) (
    input logic clk,resetn,cmd_valid,
    output logic cmd_ready,
    input logic cmd_clear,
    input logic [5:0] cmd_layer,
    input logic [12:0] cmd_position,
    input logic [39:0] cmd_x_addr,cmd_y_addr,cmd_workspace_addr,
    input logic ack,
    output logic busy,done,faulted,
    output logic [5:0] errors, // descriptor, order, vector, matvec, multihead, needs clear
    output logic [6:0] vector_errors,
    output logic [8:0] matvec_errors,
    output logic [3:0] multihead_errors,
    output logic [2:0] cache_errors,
    output logic [6:0] copy_errors,
    output logic [5:0] attention_errors,
    output logic [4:0] active_stage,completed_stages,
    output logic stage_done,
    output logic [31:0] cycles,
    output logic vec_cmd_valid,
    input logic vec_cmd_ready,
    output logic [2:0] vec_op,
    output logic [15:0] vec_length,vec_position,
    output logic [31:0] vec_epsilon,
    output logic [39:0] vec_a_addr,vec_b_addr,vec_y_addr,
    output logic vec_ack,
    input logic vec_done,
    input logic [6:0] vec_result_errors,
    output logic mv_cmd_valid,
    input logic mv_cmd_ready,
    output logic [39:0] mv_activation_addr,mv_weight_addr,mv_result_addr,mv_scale_addr,
    output logic [15:0] mv_cols,mv_rows,mv_weight_scale,
    output logic mv_int16,mv_bf16_input,mv_bf16_output,mv_scale_from_ddr,
    output logic signed [8:0] mv_shift,
    output logic mv_ack,
    input logic mv_done,
    input logic [8:0] mv_result_errors,
    output logic attn_cmd_valid,
    input logic attn_cmd_ready,
    output logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr,
    output logic [12:0] attn_tokens,attn_position,
    output logic attn_ack,
    input logic attn_done,
    input logic [5:0] attn_result_errors
);
    import bitnet_board_pkg::*;
    import bitnet_model_pkg::*;
    import bitnet_layer_pkg::*;
    localparam integer WORKSPACE_BYTES='h26000;
    localparam integer NORM='h00000,Q='h02000,K='h04000,V='h04800;
    localparam integer ATTN='h06000,ANORM='h08000,O='h0a000,RESIDUAL='h0c000;
    localparam integer POST='h0e000,GATE='h10000,UP='h14000,RELU='h18000;
    localparam integer PRODUCT='h1c000,FNORM='h20000,DOWN='h24000;
    typedef enum logic [2:0] {IDLE,VALIDATE,CHECK,PREPARE,ISSUE,WAIT_ENGINE,FINISH} state_t;
    state_t state;
    logic clearing;
    logic [5:0] layer;
    logic [12:0] position,valid_tokens[0:N_LAYERS-1];
    logic descriptor_valid;
    logic [12:0] expected_position;
    logic [39:0] x_addr,y_addr,workspace,layer_base,channel_layer_base;
`ifdef BITNET_CHANNEL_IMAGES
    import bitnet_channel_pkg::*;
`else
    localparam logic [31:0] CH_LAYER0_OFFSET=0,CH_LAYER_STRIDE_BYTES=0,CH_Q_WEIGHT_OFFSET=0,CH_K_WEIGHT_OFFSET=0,
        CH_V_WEIGHT_OFFSET=0,CH_O_WEIGHT_OFFSET=0,CH_GATE_WEIGHT_OFFSET=0,CH_UP_WEIGHT_OFFSET=0,CH_DOWN_WEIGHT_OFFSET=0;
    initial if(CHANNEL_STRIDE!=0) $fatal(1,"Per-channel weights need BITNET_CHANNEL_IMAGES and bitnet_channel_pkg");
`endif
    logic is_matvec,is_multihead;
    logic mh_ready,mh_done,mh_ack,mh_valid;
    logic [3:0] mh_errors;
    logic [2:0] mh_cache_errors;
    logic [6:0] mh_copy_errors;
    logic [5:0] mh_attention_errors;
    logic copy_valid,copy_ack;
    logic [39:0] copy_src,copy_dst;
    logic [15:0] copy_length;
    wire [40:0] x_end={1'b0,x_addr}+HIDDEN_DIM*2;
    wire [40:0] y_end={1'b0,y_addr}+HIDDEN_DIM*2;
    wire [40:0] workspace_end={1'b0,workspace}+WORKSPACE_BYTES;
    wire valid_buffers=x_addr[3:0]==0 && y_addr[3:0]==0 && workspace[3:0]==0 &&
        {1'b0,x_addr}>=SCRATCH_BASE && x_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        {1'b0,y_addr}>=SCRATCH_BASE && y_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        {1'b0,workspace}>=SCRATCH_BASE && workspace_end<=SCRATCH_BASE+SCRATCH_BYTES &&
        (x_end<={1'b0,workspace} || {1'b0,x_addr}>=workspace_end) &&
        (y_end<={1'b0,workspace} || {1'b0,y_addr}>=workspace_end) &&
        (x_addr==y_addr || x_end<={1'b0,y_addr} || y_end<={1'b0,x_addr});

    assign cmd_ready=resetn && state==IDLE;
    assign busy=state!=IDLE;
    assign is_matvec=active_stage==1 || active_stage==2 || active_stage==3 ||
                     active_stage==8 || active_stage==11 || active_stage==12 || active_stage==16;
    assign is_multihead=clearing || active_stage==6;
    assign mh_valid=is_multihead && state==ISSUE;
    assign mh_ack=(is_multihead && state==PREPARE) || state==FINISH;
    multihead_attention_controller #(.GROUP_HEADS(GROUP_HEADS)) attention (
        .clk(clk),.resetn(resetn),.cmd_valid(mh_valid),.cmd_ready(mh_ready),
        .cmd_clear(clearing),.cmd_layer(layer),.cmd_position(position),
        .cmd_q_addr(workspace+Q),.cmd_k_addr(workspace+K),
        .cmd_v_addr(workspace+V),.cmd_y_addr(workspace+ATTN),
        .ack(mh_ack),.busy(),.done(mh_done),.faulted(),.errors(mh_errors),
        .cache_errors(mh_cache_errors),.copy_errors(mh_copy_errors),
        .attention_errors(mh_attention_errors),.completed_heads(),.completed_copies(),.cycles(),
        .copy_cmd_valid(copy_valid),.copy_cmd_ready(vec_cmd_ready && is_multihead && busy),
        .copy_src_addr(copy_src),.copy_dst_addr(copy_dst),.copy_length(copy_length),
        .copy_ack(copy_ack),.copy_done(vec_done),.copy_result_errors(vec_result_errors),
        .attn_cmd_valid(attn_cmd_valid),.attn_cmd_ready(attn_cmd_ready),
        .attn_q_addr(attn_q_addr),.attn_k_addr(attn_k_addr),.attn_v_addr(attn_v_addr),.attn_y_addr(attn_y_addr),
        .attn_tokens(attn_tokens),.attn_position(attn_position),.attn_ack(attn_ack),
        .attn_done(attn_done),.attn_result_errors(attn_result_errors)
    );

    // Resident tensor addresses and complete operation descriptors remain
    // stable until engine acceptance. Every intermediate has distinct storage;
    // only Q/K RoPE updates in place. X is written only by the final residual.
    always_comb begin
        vec_op=0; vec_length=HIDDEN_DIM; vec_position={3'd0,position};
        vec_epsilon=32'h3727c5ac; // FP32 1e-5, pinned RMSNorm epsilon
        vec_a_addr=0; vec_b_addr=0; vec_y_addr=0;
        mv_activation_addr=0; mv_weight_addr=0; mv_result_addr=0; mv_scale_addr=0;
        mv_cols=HIDDEN_DIM; mv_rows=HIDDEN_DIM;
        mv_int16=0; mv_bf16_input=1; mv_bf16_output=1; mv_scale_from_ddr=1;
        mv_shift=0; mv_weight_scale=0;
        case(active_stage)
            0: begin vec_op=4; vec_a_addr=x_addr; vec_b_addr=layer_base+INPUT_NORM_OFFSET; vec_y_addr=workspace+NORM; end
            1: begin mv_activation_addr=workspace+NORM; mv_weight_addr=layer_base+Q_WEIGHT_OFFSET; mv_scale_addr=layer_base+Q_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+Q; end
            2: begin mv_activation_addr=workspace+NORM; mv_weight_addr=layer_base+K_WEIGHT_OFFSET; mv_scale_addr=layer_base+K_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+K; mv_rows=N_KV_HEADS*HEAD_DIM; end
            3: begin mv_activation_addr=workspace+NORM; mv_weight_addr=layer_base+V_WEIGHT_OFFSET; mv_scale_addr=layer_base+V_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+V; mv_rows=N_KV_HEADS*HEAD_DIM; end
            4: begin vec_op=5; vec_a_addr=workspace+Q; vec_y_addr=workspace+Q; end
            5: begin vec_op=5; vec_length=N_KV_HEADS*HEAD_DIM; vec_a_addr=workspace+K; vec_y_addr=workspace+K; end
            7: begin vec_op=4; vec_a_addr=workspace+ATTN; vec_b_addr=layer_base+ATTN_NORM_OFFSET; vec_y_addr=workspace+ANORM; end
            8: begin mv_activation_addr=workspace+ANORM; mv_weight_addr=layer_base+O_WEIGHT_OFFSET; mv_scale_addr=layer_base+O_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+O; end
            9: begin vec_op=1; vec_a_addr=x_addr; vec_b_addr=workspace+O; vec_y_addr=workspace+RESIDUAL; end
            10: begin vec_op=4; vec_a_addr=workspace+RESIDUAL; vec_b_addr=layer_base+POST_NORM_OFFSET; vec_y_addr=workspace+POST; end
            11: begin mv_activation_addr=workspace+POST; mv_weight_addr=layer_base+GATE_WEIGHT_OFFSET; mv_scale_addr=layer_base+GATE_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+GATE; mv_rows=FFN_DIM; end
            12: begin mv_activation_addr=workspace+POST; mv_weight_addr=layer_base+UP_WEIGHT_OFFSET; mv_scale_addr=layer_base+UP_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+UP; mv_rows=FFN_DIM; end
            13: begin vec_op=3; vec_length=FFN_DIM; vec_a_addr=workspace+GATE; vec_y_addr=workspace+RELU; end
            14: begin vec_op=2; vec_length=FFN_DIM; vec_a_addr=workspace+RELU; vec_b_addr=workspace+UP; vec_y_addr=workspace+PRODUCT; end
            15: begin vec_op=4; vec_length=FFN_DIM; vec_a_addr=workspace+PRODUCT; vec_b_addr=layer_base+FFN_NORM_OFFSET; vec_y_addr=workspace+FNORM; end
            16: begin mv_activation_addr=workspace+FNORM; mv_weight_addr=layer_base+DOWN_WEIGHT_OFFSET; mv_scale_addr=layer_base+DOWN_WEIGHT_SCALE_OFFSET; mv_result_addr=workspace+DOWN; mv_cols=FFN_DIM; end
            17: begin vec_op=1; vec_a_addr=workspace+RESIDUAL; vec_b_addr=workspace+DOWN; vec_y_addr=y_addr; end
            default: begin end
        endcase
        if(CHANNEL_STRIDE!=0) case(active_stage)
            1: mv_weight_addr=channel_layer_base+CH_Q_WEIGHT_OFFSET;
            2: mv_weight_addr=channel_layer_base+CH_K_WEIGHT_OFFSET;
            3: mv_weight_addr=channel_layer_base+CH_V_WEIGHT_OFFSET;
            8: mv_weight_addr=channel_layer_base+CH_O_WEIGHT_OFFSET;
            11: mv_weight_addr=channel_layer_base+CH_GATE_WEIGHT_OFFSET;
            12: mv_weight_addr=channel_layer_base+CH_UP_WEIGHT_OFFSET;
            16: mv_weight_addr=channel_layer_base+CH_DOWN_WEIGHT_OFFSET;
            default: ;
        endcase
        vec_cmd_valid=state==ISSUE && !is_matvec && !is_multihead;
        vec_ack=(state==PREPARE && !is_matvec && !is_multihead) || state==FINISH;
        mv_cmd_valid=state==ISSUE && is_matvec && !is_multihead;
        mv_ack=(state==PREPARE && is_matvec && !is_multihead) || state==FINISH;
        if(is_multihead && busy) begin
            vec_cmd_valid=copy_valid; vec_ack=copy_ack || state==FINISH;
            vec_op=0; vec_length=copy_length;
            vec_a_addr=copy_src; vec_b_addr=0; vec_y_addr=copy_dst;
        end
    end
    wire engine_ready=is_multihead ? mh_ready : is_matvec ? mv_cmd_ready : vec_cmd_ready;
    wire engine_done=is_multihead ? mh_done : is_matvec ? mv_done : vec_done;
    wire engine_failed=is_multihead ? mh_errors!=0 : is_matvec ? mv_result_errors!=0 : vec_result_errors!=0;
    always_ff @(posedge clk) begin
        if(!resetn) begin
            state<=IDLE; clearing<=0; layer<=0; position<=0; x_addr<=0; y_addr<=0; workspace<=0; layer_base<=0; channel_layer_base<=0;
            descriptor_valid<=0; expected_position<=0;
            done<=0; faulted<=0; errors<=0; vector_errors<=0; matvec_errors<=0;
            multihead_errors<=0; cache_errors<=0; copy_errors<=0; attention_errors<=0;
            active_stage<=0; completed_stages<=0; stage_done<=0; cycles<=0;
            for(integer l=0;l<N_LAYERS;l++) valid_tokens[l]<=0;
        end else begin
            stage_done<=0;
            if(busy) cycles<=cycles+1;
            if(ack && state==IDLE) begin
                done<=0; errors<=0; vector_errors<=0; matvec_errors<=0;
                multihead_errors<=0; cache_errors<=0; copy_errors<=0; attention_errors<=0;
            end
            case(state)
                IDLE: if(cmd_valid) begin
                    done<=0; errors<=0; vector_errors<=0; matvec_errors<=0;
                    multihead_errors<=0; cache_errors<=0; copy_errors<=0; attention_errors<=0;
                    active_stage<=0; completed_stages<=0; cycles<=0;
                    clearing<=cmd_clear; layer<=cmd_layer; position<=cmd_position;
                    x_addr<=cmd_x_addr; y_addr<=cmd_y_addr; workspace<=cmd_workspace_addr;
                    if(cmd_clear) state<=PREPARE;
                    else if(faulted) begin errors<=32; done<=1; end
                    else state<=VALIDATE;
                end
                VALIDATE: begin
                    descriptor_valid<=valid_buffers && layer<N_LAYERS && position<MAX_CONTEXT_LEN;
                    expected_position<=layer<N_LAYERS ? valid_tokens[layer] : 13'd0;
                    layer_base<=DDR_BASE+LAYER0_OFFSET+layer*LAYER_STRIDE_BYTES;
                    if(CHANNEL_STRIDE!=0) channel_layer_base<=CHANNEL_BASE+CH_LAYER0_OFFSET+layer*CH_LAYER_STRIDE_BYTES;
                    state<=CHECK;
                end
                CHECK: begin
                    if(!descriptor_valid) begin errors<=1; done<=1; state<=IDLE; end
                    else if(position!=expected_position) begin errors<=2; done<=1; state<=IDLE; end
                    else state<=PREPARE;
                end
                PREPARE: state<=ISSUE;
                ISSUE: if(engine_ready) state<=WAIT_ENGINE;
                WAIT_ENGINE: if(engine_done) begin
                    if(engine_failed) begin
                        if(is_multihead) begin
                            errors<=16; multihead_errors<=mh_errors; cache_errors<=mh_cache_errors;
                            copy_errors<=mh_copy_errors; attention_errors<=mh_attention_errors;
                        end else if(is_matvec) begin errors<=8; matvec_errors<=mv_result_errors; end
                        else begin errors<=4; vector_errors<=vec_result_errors; end
                        faulted<=1; state<=FINISH;
                    end else if(clearing) begin
                        for(integer l=0;l<N_LAYERS;l++) valid_tokens[l]<=0;
                        faulted<=0; state<=FINISH;
                    end else begin
                        completed_stages<=completed_stages+1; stage_done<=1;
                        if(active_stage==17) begin
                            valid_tokens[layer]<=position+1; state<=FINISH;
                        end else begin active_stage<=active_stage+1; state<=PREPARE; end
                    end
                end
                FINISH: begin done<=1; state<=IDLE; end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
