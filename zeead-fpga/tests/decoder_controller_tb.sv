`timescale 1ns / 1ps
module decoder_controller_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_clear=0,ack=0,busy,done,faulted;
    logic [31:0] cmd_token=0;
    logic [12:0] cmd_position=0,valid_tokens;
    logic [5:0] errors,layer_errors,active_stage,completed_layers;
    logic [1:0] embedding_errors;
    logic [6:0] norm_errors;
    logic stage_done;
    logic [31:0] cycles;
    logic [39:0] result_addr;
    logic emb_cmd_valid,emb_cmd_ready,emb_ack,emb_done=0;
    logic [31:0] emb_token;
    logic [39:0] emb_y_addr;
    logic [1:0] emb_result_errors=0;
    logic layer_cmd_valid,layer_cmd_ready,layer_clear,layer_ack,layer_done=0;
    logic [5:0] layer_index,layer_result_errors=0;
    logic [12:0] layer_position;
    logic [39:0] layer_x_addr,layer_y_addr,layer_workspace_addr;
    logic vec_cmd_valid,vec_cmd_ready,vec_ack,vec_done=0;
    logic [2:0] vec_op;
    logic [15:0] vec_length;
    logic [31:0] vec_epsilon;
    logic [39:0] vec_a_addr,vec_b_addr,vec_y_addr;
    logic [6:0] vec_result_errors=0;
    decoder_controller dut(.*);
    localparam logic [39:0] W=40'h852e75000,A=W+'h40000,B=W+'h42000,Y=W+'h44000;
    integer ticks=0,commands=0,pending=0,kind=0,issued=0,pulses=0;
    integer expected_token,expected_position,expected_valid=0;
    integer peer_prefix[0:29];
    integer failing_stage=-1;
    logic [6:0] injected=0,pending_error=0;
    logic expected_clear=0,expected_faulted=0,seed_stale=0;
    logic held_emb=0,held_layer=0,held_vec=0;
    wire [71:0] ed={emb_token,emb_y_addr};
    wire [139:0] ld={layer_clear,layer_index,layer_position,layer_x_addr,layer_y_addr,layer_workspace_addr};
    wire [170:0] vd={vec_op,vec_length,vec_epsilon,vec_a_addr,vec_b_addr,vec_y_addr};
    logic [71:0] last_ed;
    logic [139:0] last_ld;
    logic [170:0] last_vd;
    assign emb_cmd_ready=resetn && pending==0 && ticks%7<2;
    assign layer_cmd_ready=resetn && pending==0 && ticks%11<3;
    assign vec_cmd_ready=resetn && pending==0 && ticks%13<4;
    always @(posedge clk) begin
        ticks++;
        if(ticks>10000000) $fatal(1,"Decoder timeout");
        if(!resetn) begin
            pending<=0; emb_done<=0; layer_done<=0; vec_done<=0;
            emb_result_errors<=0; layer_result_errors<=0; vec_result_errors<=0;
            held_emb<=0; held_layer<=0; held_vec<=0;
            for(integer l=0;l<30;l++) peer_prefix[l]<=0;
        end else begin
            if(held_emb && (!emb_cmd_valid || ed!==last_ed)) $fatal(1,"Unstable embedding command");
            if(held_layer && (!layer_cmd_valid || ld!==last_ld)) $fatal(1,"Unstable layer command");
            if(held_vec && (!vec_cmd_valid || vd!==last_vd)) $fatal(1,"Unstable norm command");
            held_emb<=emb_cmd_valid && !emb_cmd_ready; last_ed<=ed;
            held_layer<=layer_cmd_valid && !layer_cmd_ready; last_ld<=ld;
            held_vec<=vec_cmd_valid && !vec_cmd_ready; last_vd<=vd;
            if(stage_done) pulses++;
            if((int'(emb_cmd_valid)+int'(layer_cmd_valid)+int'(vec_cmd_valid))>1)
                $fatal(1,"Concurrent child commands");
            if((emb_ack || layer_ack || vec_ack) && pending) $fatal(1,"ACK before drain");
            if(seed_stale) begin
                emb_done<=1; layer_done<=1; vec_done<=1;
                emb_result_errors<=3; layer_result_errors<=63; vec_result_errors<=127;
            end
            if(emb_ack) begin emb_done<=0; emb_result_errors<=0; end
            if(layer_ack) begin layer_done<=0; layer_result_errors<=0; end
            if(vec_ack) begin vec_done<=0; vec_result_errors<=0; end
            if(pending>0) begin
                pending<=pending-1;
                if(pending==1) case(kind)
                    0: begin emb_done<=1; emb_result_errors<=pending_error[1:0]; end
                    1: begin
                        layer_done<=1; layer_result_errors<=pending_error[5:0];
                        if(!pending_error) begin
                            if(expected_clear) for(integer l=0;l<30;l++) peer_prefix[l]<=0;
                            else peer_prefix[issued-2]<=expected_position+1;
                        end
                    end
                    2: begin vec_done<=1; vec_result_errors<=pending_error; end
                endcase
            end
            if(emb_cmd_valid && emb_cmd_ready) begin
                if(expected_clear || issued!=0 || emb_token!==expected_token || emb_y_addr!==A || emb_done)
                    $fatal(1,"Bad embedding dispatch");
                kind<=0; pending<=2+ticks%5; pending_error<=failing_stage==0 ? injected : 0; issued++;
            end
            if(layer_cmd_valid && layer_cmd_ready) begin
                if(layer_done || layer_clear!==expected_clear || pending) $fatal(1,"Bad layer admission");
                if(expected_clear) begin
                    if(issued!=0) $fatal(1,"Extra clear dispatch");
                end else if(issued<1 || issued>30 || layer_index!=issued-1 ||
                            layer_position!=expected_position || peer_prefix[issued-1]!=expected_position ||
                            layer_x_addr!==((issued%2) ? A : B) ||
                            layer_y_addr!==((issued%2) ? B : A) || layer_workspace_addr!==W)
                    $fatal(1,"Bad layer order/buffers/prefix at %0d",issued);
                kind<=1; pending<=2+ticks%5;
                pending_error<=failing_stage==(expected_clear ? 100 : issued) ? injected : 0; issued++;
            end
            if(vec_cmd_valid && vec_cmd_ready) begin
                if(expected_clear || issued!=31 || vec_done || vec_op!=4 || vec_length!=2560 ||
                   vec_epsilon!==32'h3727c5ac || vec_a_addr!==A ||
                   vec_b_addr!==40'h800000000+1076310016 || vec_y_addr!==Y || result_addr!==Y)
                    $fatal(1,"Bad final norm dispatch");
                kind<=2; pending<=2+ticks%5; pending_error<=failing_stage==31 ? injected : 0; issued++;
            end
        end
    end
    task automatic run(input logic clear,input integer token,pos,expected_error,
                       input integer fail_at=-1,input logic [6:0] fail_bits=1);
        integer expected_issued,expected_pulses,expected_layers;
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Decoder not ready");
        expected_clear=clear; expected_token=token; expected_position=pos;
        failing_stage=fail_at; injected=fail_bits; issued=0; pulses=0;
        cmd_clear=clear; cmd_token=token; cmd_position=pos; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_clear=1; cmd_token='1; cmd_position='1;
        while(!done) begin
            // All command inputs/ACKs are hostile while a token is executing.
            cmd_valid=busy; ack=1; @(negedge clk); #1; cmd_valid=0; ack=0;
        end
        expected_issued=expected_error==1 || expected_error==2 || expected_error==32 ? 0 :
                        clear ? 1 : fail_at>=0 ? fail_at+1 : 32;
        expected_pulses=clear || expected_issued==0 ? 0 : fail_at>=0 ? fail_at : 32;
        expected_layers=expected_pulses<=1 ? 0 : expected_pulses>=31 ? 30 : expected_pulses-1;
        if(expected_error==0) begin
            if(clear) begin expected_valid=0; expected_faulted=0; end
            else expected_valid++;
        end else if(expected_error==4 || expected_error==8 || expected_error==16) expected_faulted=1;
        if(busy || !cmd_ready || errors!==expected_error[5:0] || valid_tokens!=expected_valid ||
           faulted!==expected_faulted || issued!=expected_issued || pulses!=expected_pulses ||
           completed_layers!=expected_layers || pending ||
           embedding_errors!==(expected_error==4 ? fail_bits[1:0] : 2'd0) ||
           layer_errors!==(expected_error==8 ? fail_bits[5:0] : 6'd0) ||
           norm_errors!==(expected_error==16 ? fail_bits : 7'd0))
            $fatal(1,"Decoder result mismatch cmd=%0d e=%h issued=%0d pulses=%0d layers=%0d valid=%0d",
                   commands,errors,issued,pulses,completed_layers,valid_tokens);
        repeat(2) @(negedge clk);
        if(!done || errors!==expected_error[5:0]) $fatal(1,"Lost decoder completion");
        commands++;
        if(commands%2==0) begin
            ack=1; @(negedge clk); #1; ack=0;
            if(done || errors || embedding_errors || layer_errors || norm_errors || faulted!==expected_faulted)
                $fatal(1,"ACK modified context or failed to clear completion");
        end
    endtask
    initial begin
        repeat(4) @(negedge clk); #1; resetn=1;
        seed_stale=1; @(negedge clk); #1; seed_stale=0;
        run(0,0,1,2); run(0,128256,0,1); run(0,-1,0,1);
        run(0,0,4096,1); run(0,0,8191,1);
        for(integer p=0;p<($test$plusargs("BOUNDED") ? 2 : 4096);p++) run(0,(p*31)%128256,p,0);
        run(0,0,4096,1); run(0,0,4095,2);
        run(1,-1,8191,0); run(0,128255,0,0);
        // Every layer failure can leave a partial model-wide KV commit.
        for(integer s=0;s<32;s++) begin
            run(0,7,1,s==0 ? 4 : s==31 ? 16 : 8,s);
            run(0,8,1,32); run(1,0,0,0); run(0,9,0,0);
        end
        for(integer b=0;b<7;b++) begin
            run(0,7,1,16,31,7'b1<<b); run(1,0,0,0); run(0,9,0,0);
        end
        for(integer b=0;b<6;b++) begin
            run(1,0,0,8,100,7'b1<<b); run(0,7,1,32);
            run(1,0,0,0); run(0,9,0,0);
        end
        run(0,7,1,4,0,2); run(1,0,0,0); run(0,9,0,0);
        // Reset the sequencer and peers during a partially committed token.
        @(negedge clk); #1;
        expected_clear=0; expected_token=10; expected_position=1;
        failing_stage=-1; injected=0; issued=0; pulses=0;
        cmd_clear=0; cmd_token=10; cmd_position=1; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        wait(issued==16 && pending!=0); @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        expected_valid=0; expected_faulted=0;
        @(negedge clk); #1;
        if(busy || done || errors || faulted || valid_tokens || pending)
            $fatal(1,"Decoder reset retained partial context");
        run(0,11,0,0);
        $display("PASS: %0d decoder commands",commands); $finish;
    end
endmodule
