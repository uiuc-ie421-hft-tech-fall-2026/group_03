`timescale 1ns / 1ps
module decoder_engine_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_clear=0,ack=0,busy,done,faulted;
    logic [31:0] cmd_token=0,cycles;
    logic [12:0] cmd_position=0,valid_tokens;
    logic [5:0] errors,layer_errors,active_stage,completed_layers;
    logic [1:0] embedding_errors;
    logic [6:0] norm_errors;
    logic [39:0] result_addr;
    logic stage_done;
    logic direct_cmd_valid=0,direct_cmd_ready,direct_ack=0,direct_busy;
    logic engines_idle=1;
    logic vec_cmd_valid,vec_cmd_ready,vec_ack,vec_done=0;
    logic [2:0] vec_op;
    logic [15:0] vec_length,vec_position;
    logic [31:0] vec_epsilon;
    logic [39:0] vec_a_addr,vec_b_addr,vec_y_addr;
    logic [6:0] vec_result_errors=0;
    logic mv_cmd_valid,mv_cmd_ready,mv_ack,mv_done=0;
    logic [39:0] mv_activation_addr,mv_weight_addr,mv_result_addr,mv_scale_addr;
    logic [15:0] mv_cols,mv_rows,mv_weight_scale;
    logic mv_int16,mv_bf16_input,mv_bf16_output,mv_scale_from_ddr;
    logic signed [8:0] mv_shift;
    logic [8:0] mv_result_errors=0;
    logic attn_cmd_valid,attn_cmd_ready,attn_ack,attn_done=0;
    logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr;
    logic [12:0] attn_tokens,attn_position;
    logic [5:0] attn_result_errors=0;
    decoder_engine dut(
        .clk(clk),
        .resetn(resetn),
        .engines_idle(engines_idle),
        .cmd_valid(cmd_valid),
        .cmd_ready(cmd_ready),
        .cmd_clear(cmd_clear),
        .cmd_token(cmd_token),
        .cmd_position(cmd_position),
        .ack(ack),
        .busy(busy),
        .done(done),
        .faulted(faulted),
        .errors(errors),
        .embedding_errors(embedding_errors),
        .layer_errors(layer_errors),
        .norm_errors(norm_errors),
        .active_stage(active_stage),
        .completed_layers(completed_layers),
        .stage_done(stage_done),
        .valid_tokens(valid_tokens),
        .cycles(cycles),
        .result_addr(result_addr),
        .direct_cmd_valid(direct_cmd_valid),
        .direct_cmd_ready(direct_cmd_ready),
        .direct_cmd_clear('0),
        .direct_cmd_layer('0),
        .direct_cmd_position('0),
        .direct_cmd_x_addr('0),
        .direct_cmd_y_addr('0),
        .direct_cmd_workspace_addr('0),
        .direct_ack(direct_ack),
        .direct_busy(direct_busy),
        .direct_done(),
        .direct_faulted(),
        .direct_errors(),
        .direct_vector_errors(),
        .direct_matvec_errors(),
        .direct_multihead_errors(),
        .direct_cache_errors(),
        .direct_copy_errors(),
        .direct_attention_errors(),
        .direct_active_stage(),
        .direct_completed_stages(),
        .direct_stage_done(),
        .direct_cycles(),
        .vec_cmd_valid(vec_cmd_valid),
        .vec_cmd_ready(vec_cmd_ready),
        .vec_op(vec_op),
        .vec_length(vec_length),
        .vec_position(vec_position),
        .vec_epsilon(vec_epsilon),
        .vec_a_addr(vec_a_addr),
        .vec_b_addr(vec_b_addr),
        .vec_y_addr(vec_y_addr),
        .vec_ack(vec_ack),
        .vec_done(vec_done),
        .vec_result_errors(vec_result_errors),
        .mv_cmd_valid(mv_cmd_valid),
        .mv_cmd_ready(mv_cmd_ready),
        .mv_activation_addr(mv_activation_addr),
        .mv_weight_addr(mv_weight_addr),
        .mv_result_addr(mv_result_addr),
        .mv_scale_addr(mv_scale_addr),
        .mv_cols(mv_cols),
        .mv_rows(mv_rows),
        .mv_weight_scale(mv_weight_scale),
        .mv_int16(mv_int16),
        .mv_bf16_input(mv_bf16_input),
        .mv_bf16_output(mv_bf16_output),
        .mv_scale_from_ddr(mv_scale_from_ddr),
        .mv_shift(mv_shift),
        .mv_ack(mv_ack),
        .mv_done(mv_done),
        .mv_result_errors(mv_result_errors),
        .attn_cmd_valid(attn_cmd_valid),
        .attn_cmd_ready(attn_cmd_ready),
        .attn_q_addr(attn_q_addr),
        .attn_k_addr(attn_k_addr),
        .attn_v_addr(attn_v_addr),
        .attn_y_addr(attn_y_addr),
        .attn_tokens(attn_tokens),
        .attn_position(attn_position),
        .attn_ack(attn_ack),
        .attn_done(attn_done),
        .attn_result_errors(attn_result_errors)
    );
    localparam logic [39:0] SCRATCH=40'h852e75000,CACHE=40'h840275000;
    localparam logic [39:0] X=SCRATCH+40'h40000,Y=SCRATCH+40'h42000,W=SCRATCH;
    integer ticks=0,commands=0,pending=0,kind=0,peer_stage=0;
    integer phase=0,token=0,fail_phase=-1,fail_layer=-1,issued_embed=0,issued_norm=0;
    integer issued_copy=0,issued_head=0,issued_vec=0,issued_mv=0,stage_pulses=0;
    integer expected_layer=0,expected_position=0,fail_stage=-1,fail_copy=-1,fail_head=-1;
    logic fail_pending;
    logic [39:0] ex,ey,ew,base,ea,eb,ez,es;
    integer eop,elen,erows,etype;
    logic held_vec=0,held_mv=0,held_attn=0;
    wire [186:0] vd={vec_op,vec_length,vec_position,vec_epsilon,vec_a_addr,vec_b_addr,vec_y_addr};
    wire [220:0] md={mv_activation_addr,mv_weight_addr,mv_result_addr,mv_scale_addr,mv_cols,mv_rows,
                           mv_weight_scale,mv_int16,mv_bf16_input,mv_bf16_output,mv_scale_from_ddr,mv_shift};
    wire [185:0] ad={attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr,attn_tokens,attn_position};
    logic [186:0] last_vd;
    logic [220:0] last_md;
    logic [185:0] last_ad;
    assign vec_cmd_ready=resetn && pending==0 && ticks%7<3;
    assign mv_cmd_ready=resetn && pending==0 && ticks%11<4;
    assign attn_cmd_ready=resetn && pending==0 && ticks%13<5;
    `include "layer_descriptor_oracle.svh"
    always @(posedge clk) begin
        ticks++;
        if(ticks>20000000) $fatal(1,"Layer controller timeout");
        if(!resetn) begin
            pending<=0; vec_done<=0; mv_done<=0; attn_done<=0;
            vec_result_errors<=0; mv_result_errors<=0; attn_result_errors<=0;
            held_vec<=0; held_mv<=0; held_attn<=0;
        end else begin
            if(held_vec && (!vec_cmd_valid || vd!==last_vd)) $fatal(1,"Unstable vector descriptor");
            if(held_mv && (!mv_cmd_valid || md!==last_md)) $fatal(1,"Unstable matvec descriptor");
            if(held_attn && (!attn_cmd_valid || ad!==last_ad)) $fatal(1,"Unstable attention descriptor");
            held_vec<=vec_cmd_valid&&!vec_cmd_ready; last_vd<=vd;
            held_mv<=mv_cmd_valid&&!mv_cmd_ready; last_md<=md;
            held_attn<=attn_cmd_valid&&!attn_cmd_ready; last_ad<=ad;
            if((vec_cmd_valid && mv_cmd_valid) || (vec_cmd_valid && attn_cmd_valid) ||
               (mv_cmd_valid && attn_cmd_valid)) $fatal(1,"Overlapping engine commands");
            if(stage_done) stage_pulses++;
            if(busy && direct_cmd_ready) $fatal(1,"Direct layer command admitted during decoder");
            if(vec_ack) begin
                if(pending && kind==0) $fatal(1,"Early vector ACK");
                vec_done<=0; vec_result_errors<=0;
            end
            if(mv_ack) begin
                if(pending && kind==1) $fatal(1,"Early matvec ACK");
                mv_done<=0; mv_result_errors<=0;
            end
            if(attn_ack) begin
                if(pending && kind==2) $fatal(1,"Early attention ACK");
                attn_done<=0; attn_result_errors<=0;
            end
            if(pending>0) begin
                pending<=pending-1;
                if(pending==1) begin
                    case(kind)
                        0: begin vec_done<=1; vec_result_errors<=fail_pending ? 7'h40 : 0; end
                        1: begin mv_done<=1; mv_result_errors<=fail_pending ? 9'h100 : 0; end
                        2: begin attn_done<=1; attn_result_errors<=fail_pending ? 6'h10 : 0; end
                    endcase
                    if(!fail_pending) begin
                        if(phase==0) begin phase=1; peer_stage=0; end
                        else if(phase==2) phase=3;
                        else if(peer_stage!=6 || (kind==2 && issued_head==20)) begin
                            if(peer_stage==17) begin
                                if(expected_layer==29) phase=2;
                                else begin expected_layer++; peer_stage=0; issued_copy=0; issued_head=0; end
                            end else peer_stage++;
                        end
                    end
                end
            end
            if(vec_cmd_valid && vec_cmd_ready) begin
                if(pending || vec_done || !busy) $fatal(1,"Vector engine ownership/stale done");
                if(phase==0) begin
                    if(vec_op!=0 || vec_length!=2560 || vec_a_addr!==40'h800001000+token*40'd5120 || vec_y_addr!==X)
                        $fatal(1,"Bad integrated embedding command");
                    issued_embed++; fail_pending=fail_phase==0;
                end else if(phase==2) begin
                    if(vec_op!=4 || vec_length!=2560 || vec_a_addr!==X || vec_b_addr!==40'h800000000+1076310016 ||
                       vec_y_addr!==SCRATCH+'h44000 || vec_epsilon!==32'h3727c5ac)
                        $fatal(1,"Bad integrated final norm");
                    issued_norm++; fail_pending=fail_phase==2;
                end else if(phase==1) begin
                ex=expected_layer%2 ? Y : X; ey=expected_layer%2 ? X : Y; ew=W;
                expected_descriptor();
                if(peer_stage==6) begin
                    if(issued_copy>=10 || issued_head || vec_op!=0 || vec_length!=128 ||
                       vec_a_addr!==(ew+(issued_copy<5 ? 'h4000 : 'h4800)+issued_copy%5*256) ||
                       vec_y_addr!==row(expected_layer,issued_copy/5,issued_copy%5,expected_position))
                        $fatal(1,"Incorrect layer cache copy %0d",issued_copy);
                    fail_pending=expected_layer==fail_layer && issued_copy==fail_copy; issued_copy++;
                end else begin
                    if(etype!=0 || vec_op!=eop || vec_length!=elen || vec_position!=expected_position ||
                       vec_epsilon!==32'h3727c5ac || vec_a_addr!==ea || vec_b_addr!==eb || vec_y_addr!==ez)
                        $fatal(1,"Incorrect vector stage %0d l=%0d p=%0d",peer_stage,expected_layer,expected_position);
                    fail_pending=expected_layer==fail_layer && peer_stage==fail_stage; issued_vec++;
                end
                end else $fatal(1,"Extra vector command");
                kind=0; pending<=5+ticks%4;
            end
            if(mv_cmd_valid && mv_cmd_ready) begin
                if(pending || mv_done || !busy || phase!=1) $fatal(1,"Matvec engine ownership/stale done");
                ex=expected_layer%2 ? Y : X; ey=expected_layer%2 ? X : Y; ew=W;
                expected_descriptor();
                if(etype!=1 || mv_activation_addr!==ea || mv_weight_addr!==eb || mv_scale_addr!==es ||
                   mv_result_addr!==ez || mv_cols!=elen || mv_rows!=erows || mv_int16 ||
                   !mv_bf16_input || !mv_bf16_output || !mv_scale_from_ddr || mv_shift || mv_weight_scale)
                    $fatal(1,"Incorrect matvec stage %0d l=%0d",peer_stage,expected_layer);
                fail_pending=expected_layer==fail_layer && peer_stage==fail_stage; issued_mv++; kind=1; pending<=5+ticks%5;
            end
            if(attn_cmd_valid && attn_cmd_ready) begin
                if(pending || attn_done || !busy || phase!=1 || peer_stage!=6 || issued_copy!=10 || issued_head>=20 ||
                   attn_q_addr!==ew+'h2000+issued_head*256 || attn_y_addr!==ew+'h6000+issued_head*256 ||
                   attn_k_addr!==row(expected_layer,0,issued_head/4,0) ||
                   attn_v_addr!==row(expected_layer,1,issued_head/4,0) ||
                   attn_tokens!=expected_position+1 || attn_position!=expected_position)
                    $fatal(1,"Incorrect attention in layer l=%0d p=%0d h=%0d",expected_layer,expected_position,issued_head);
                fail_pending=expected_layer==fail_layer && issued_head==fail_head; issued_head++; kind=2; pending<=5+ticks%6;
            end
        end
    end
    task automatic run(input integer clear,t,p,error);
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Decoder not ready");
        token=t; expected_position=p; expected_layer=0; phase=0; peer_stage=0;
        issued_copy=0; issued_head=0; issued_vec=0; issued_mv=0; issued_embed=0; issued_norm=0; stage_pulses=0;
        cmd_clear=clear; cmd_token=t; cmd_position=p; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_clear=1; cmd_token='1; cmd_position='1;
        while(!done) begin
            cmd_valid=busy; ack=1; direct_cmd_valid=busy; direct_ack=1;
            @(negedge clk); #1; cmd_valid=0; ack=0; direct_cmd_valid=0; direct_ack=0;
        end
        if(busy || errors!==error[5:0] || pending || vec_done || mv_done || attn_done || direct_busy)
            $fatal(1,"Integrated decoder completion e=%h expected=%h",errors,error);
        if(error==0 && !clear && (phase!=3 || issued_embed!=1 || issued_norm!=1 ||
           issued_vec!=300 || issued_mv!=210 || completed_layers!=30 || stage_pulses!=32 || valid_tokens!=p+1))
            $fatal(1,"Incomplete integrated token vec=%0d mv=%0d layers=%0d pulses=%0d",issued_vec,issued_mv,completed_layers,stage_pulses);
        if((clear || error==1 || error==2 || error==32) &&
           (issued_embed || issued_norm || issued_vec || issued_mv || issued_copy || issued_head))
            $fatal(1,"Clear/rejected command caused DMA");
        if(error==4 && embedding_errors!=2) $fatal(1,"Lost embedding error");
        if(error==16 && norm_errors!=7'h40) $fatal(1,"Lost norm error");
        if(error==8 && layer_errors!=(fail_copy>=0 || fail_head>=0 ? 16 :
              fail_stage==1 || fail_stage==2 || fail_stage==3 || fail_stage==8 ||
              fail_stage==11 || fail_stage==12 || fail_stage==16 ? 8 : 4))
            $fatal(1,"Lost integrated layer error");
        if(error>=4 && !faulted) $fatal(1,"Failure did not poison decoder");
        if(clear && error==0 && (faulted || valid_tokens)) $fatal(1,"Clear did not reset decoder");
        commands++;
    endtask
    task automatic recover;
        fail_phase=-1; fail_layer=-1; fail_stage=-1; fail_copy=-1; fail_head=-1;
        run(0,7,0,32); run(1,0,0,0); run(0,8,0,0);
    endtask
    initial begin
        repeat(4) @(negedge clk); #1; resetn=1;
        engines_idle=0;
        repeat(4) @(negedge clk);
        if(cmd_ready || direct_cmd_ready) $fatal(1,"Admission with busy DMA engines");
        engines_idle=1;
        run(0,128256,0,1); run(0,0,1,2);
        for(integer p=0;p<5;p++) run(0,p==0 ? 128000 : 9906,p,0);
        run(1,0,0,0);
        fail_phase=0; run(0,7,0,4); recover();
        fail_phase=2; run(0,7,1,16); recover();
        for(integer l=0;l<30;l++) begin
            fail_layer=l; fail_stage=l%18;
            if(fail_stage==6) begin fail_stage=-1; fail_copy=9; end
            run(0,7,1,8); recover();
        end
        fail_layer=29; fail_head=19; run(0,7,1,8); recover();
        $display("PASS: %0d decoder commands",commands); $finish;
    end
endmodule
