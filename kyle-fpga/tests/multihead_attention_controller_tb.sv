`timescale 1ns / 1ps
module multihead_attention_controller_tb #(parameter integer GROUP_HEADS=1);
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_clear=0,ack=0,busy,done,faulted;
    logic [5:0] cmd_layer=0;
    logic [12:0] cmd_position=0;
    logic [39:0] cmd_q_addr,cmd_k_addr,cmd_v_addr,cmd_y_addr;
    logic [3:0] errors,completed_copies;
    logic [2:0] cache_errors;
    logic [6:0] copy_errors;
    logic [5:0] attention_errors,completed_heads;
    logic [31:0] cycles;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done=0;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    logic [6:0] copy_result_errors=0;
    logic attn_cmd_valid,attn_cmd_ready,attn_ack,attn_done=0;
    logic [39:0] attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr;
    logic [12:0] attn_tokens,attn_position;
    logic [5:0] attn_result_errors=0;
    multihead_attention_controller #(.GROUP_HEADS(GROUP_HEADS)) dut(.*);
    localparam logic [39:0] DDR=40'h800000000,LIMIT=40'h880000000;
    localparam logic [39:0] CACHE=40'h840275000,SCRATCH=40'h852e75000;
    localparam logic [39:0] Q=SCRATCH+40'h60ff0,K=SCRATCH+40'h80ff0;
    localparam logic [39:0] V=SCRATCH+40'ha0ff0,Y=SCRATCH+40'hc0ff0;
    integer ticks=0,commands=0,copy_pending=0,attn_pending=0,issued_copy=0,issued_head=0;
    integer copy_fail=-1,attn_fail=-1,expected_layer,expected_position;
    logic [6:0] copy_fault=7'h40;
    logic [5:0] attn_fault=6'h10;
    logic [39:0] expected_q,expected_k,expected_v,expected_y;
    logic held_copy=0,held_attn=0;
    logic [95:0] last_copy;
    logic [185:0] last_attn;
    wire [95:0] copy_descriptor={copy_src_addr,copy_dst_addr,copy_length};
    wire [185:0] attn_descriptor={attn_q_addr,attn_k_addr,attn_v_addr,attn_y_addr,attn_tokens,attn_position};
    assign copy_cmd_ready=resetn && copy_pending==0 && ticks%5!=0;
    assign attn_cmd_ready=resetn && attn_pending==0 && ticks%7!=0;
    function automatic logic [39:0] row(input integer l,kind,h,p);
        row=CACHE+(((l*2+kind)*5+h)*4096+p)*256;
    endfunction
    always @(posedge clk) begin
        ticks++;
        if(ticks>5000000) $fatal(1,"Multihead controller timeout");
        if(!resetn) begin
            copy_pending<=0; attn_pending<=0; copy_done<=0; attn_done<=0;
            copy_result_errors<=0; attn_result_errors<=0; held_copy<=0; held_attn<=0;
        end else begin
            if(held_copy && (!copy_cmd_valid || copy_descriptor!==last_copy)) $fatal(1,"Unstable copy descriptor");
            if(held_attn && (!attn_cmd_valid || attn_descriptor!==last_attn)) $fatal(1,"Unstable attention descriptor");
            held_copy<=copy_cmd_valid&&!copy_cmd_ready; last_copy<=copy_descriptor;
            held_attn<=attn_cmd_valid&&!attn_cmd_ready; last_attn<=attn_descriptor;
            if(copy_cmd_valid && attn_cmd_valid) $fatal(1,"Overlapping engine ownership");
            if(copy_ack) begin
                if(copy_pending) $fatal(1,"Early copy ACK");
                copy_done<=0; copy_result_errors<=0;
            end
            if(attn_ack) begin
                if(attn_pending) $fatal(1,"Early attention ACK");
                attn_done<=0; attn_result_errors<=0;
            end
            if(copy_pending>0) begin
                copy_pending<=copy_pending-1;
                if(copy_pending==1) begin
                    copy_done<=1; copy_result_errors<=(issued_copy-1==copy_fail) ? copy_fault : 0;
                end
            end
            if(attn_pending>0) begin
                attn_pending<=attn_pending-1;
                if(attn_pending==1) begin
                    attn_done<=1; attn_result_errors<=(issued_head-GROUP_HEADS==attn_fail) ? attn_fault : 0;
                end
            end
            if(copy_cmd_valid && copy_cmd_ready) begin
                if(copy_done || copy_pending || issued_copy>=10 || copy_length!=128 ||
                   copy_src_addr!==((issued_copy<5 ? expected_k : expected_v)+issued_copy%5*256) ||
                   copy_dst_addr!==row(expected_layer,issued_copy/5,issued_copy%5,expected_position))
                    $fatal(1,"Incorrect copy in multihead command");
                issued_copy++; copy_pending<=2+ticks%4;
            end
            if(attn_cmd_valid && attn_cmd_ready) begin
                if(attn_done || attn_pending || copy_pending || issued_copy!=10 || issued_head>=20 ||
                   attn_q_addr!==expected_q+issued_head*256 || attn_y_addr!==expected_y+issued_head*256 ||
                   attn_k_addr!==row(expected_layer,0,issued_head/4,0) ||
                   attn_v_addr!==row(expected_layer,1,issued_head/4,0) ||
                   attn_tokens!=expected_position+1 || attn_position!=expected_position)
                    $fatal(1,"Incorrect grouped-query attention descriptor l=%0d p=%0d h=%0d",expected_layer,expected_position,issued_head);
                issued_head+=GROUP_HEADS; attn_pending<=2+ticks%5;
            end
        end
    end
    task automatic reset_all;
        @(negedge clk); resetn=0; cmd_valid=0; ack=0; copy_fail=-1; attn_fail=-1;
        repeat(3) @(negedge clk); #1; resetn=1;
        @(negedge clk); #1;
        if(busy || done || faulted || !cmd_ready) $fatal(1,"Bad multihead reset");
    endtask
    task automatic start(input integer clear,l,p,input logic [39:0] q,k,v,y);
        @(negedge clk); #1; if(!cmd_ready) $fatal(1,"Controller not ready");
        cmd_clear=clear; cmd_layer=l; cmd_position=p;
        cmd_q_addr=q; cmd_k_addr=k; cmd_v_addr=v; cmd_y_addr=y; cmd_valid=1;
        expected_layer=l; expected_position=p; expected_q=q; expected_k=k; expected_v=v; expected_y=y;
        issued_copy=0; issued_head=0;
        @(negedge clk); #1; cmd_valid=0;
        cmd_clear=1; cmd_layer=63; cmd_position=8191;
        cmd_q_addr='1; cmd_k_addr='1; cmd_v_addr='1; cmd_y_addr='1;
    endtask
    task automatic finish(input integer error,copies,heads,cache_error);
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[3:0] || completed_copies!=copies ||
           completed_heads!=heads || issued_copy!=copies || issued_head!=heads ||
           cache_errors!==cache_error[2:0] || copy_pending || attn_pending || copy_done || attn_done)
            $fatal(1,"Multihead completion mismatch errors=%h cache=%h copies=%0d heads=%0d",errors,cache_errors,completed_copies,completed_heads);
        if((cache_error==4 && copy_errors!==copy_fault) || (cache_error!=4 && copy_errors) ||
           (error==4 && attention_errors!==attn_fault) || (error!=4 && attention_errors))
            $fatal(1,"Child error not propagated");
        if((error==4 || error==8) && !faulted) $fatal(1,"Failed attention did not require clear");
        if((error==1 && cycles!=2) || (error==8 && cycles!=0))
            $fatal(1,"Descriptor/fault completion latency changed: error=%0d cycles=%0d",error,cycles);
        commands++;
        if(commands%2==0) begin
            repeat(3) @(negedge clk);
            if(!done || errors!==error[3:0]) $fatal(1,"Completion did not hold");
            ack=1; @(negedge clk); #1; ack=0;
            if(done || errors || cache_errors || copy_errors || attention_errors) $fatal(1,"ACK did not clear status");
            if((error==4 || error==8) && !faulted) $fatal(1,"ACK incorrectly cleared faulted state");
        end
    endtask
    task automatic clear_all;
        start(1,63,8191,0,0,0,0); finish(0,0,0,0);
        if(faulted) $fatal(1,"Clear did not recover context");
    endtask
    task automatic normal(input integer l,p);
        start(0,l,p,Q,K,V,p%2 ? Q : Y); finish(0,10,20,0);
        if(faulted) $fatal(1,"Good command faulted");
    endtask
    task automatic bad_buffer(input logic [39:0] q,k,v,y,input integer error,cache_error);
        start(0,0,0,q,k,v,y); finish(error,0,0,cache_error);
    endtask
    initial begin
        reset_all();
        for(integer l=0;l<($test$plusargs("BOUNDED") ? 2 : 30);l++) normal(l,0);
        if($test$plusargs("BOUNDED")) normal(29,0);
        for(integer p=1;p<($test$plusargs("BOUNDED") ? 4 : 4096);p++) normal(29,p);
        start(0,29,4095,Q,K,V,Y); finish(2,0,0,2);
        start(0,29,4096,Q,K,V,Y); finish(1,0,0,0);
        start(0,0,2,Q,K,V,Y); finish(2,0,0,2);
        start(0,30,0,Q,K,V,Y); finish(1,0,0,0);
        start(0,63,0,Q,K,V,Y); finish(1,0,0,0);
        start(0,0,8191,Q,K,V,Y); finish(1,0,0,0);
        clear_all();
        bad_buffer(Q+1,K,V,Y,1,0); bad_buffer(Q,K,V,Y+1,1,0);
        bad_buffer(DDR-16,K,V,Y,1,0); bad_buffer(LIMIT-16,K,V,Y,1,0);
        bad_buffer(40'hfffffffff0,K,V,Y,1,0); bad_buffer(CACHE,K,V,Y,1,0);
        bad_buffer(CACHE-5104,K,V,Y,1,0);
        bad_buffer(Q,K,V,SCRATCH-16,1,0); bad_buffer(Q,K,V,SCRATCH+16777216-16,1,0);
        bad_buffer(Q,K,V,CACHE,1,0); bad_buffer(Q,K,V,Q+16,1,0); bad_buffer(Q,K,V,Q-16,1,0);
        bad_buffer(Q,K+1,V,Y,2,1); bad_buffer(Q,K,V+1,Y,2,1);
        bad_buffer(Q,CACHE,V,Y,2,1); bad_buffer(Q,K,LIMIT-16,Y,2,1);
        // Safe reuse: all source K/V copies finish before output overwrites them.
        start(0,0,0,CACHE-5120,K,V,K); finish(0,10,20,0);
        start(0,0,1,LIMIT-5120,K,V,V); finish(0,10,20,0);
        for(integer n=0;n<10;n++) begin
            clear_all(); normal(0,0); copy_fail=n; copy_fault=1<<(n%7);
            start(0,0,1,Q,K,V,Y); finish(2,n+1,0,4);
            if(faulted) $fatal(1,"Uncommitted copy failure prevented retry");
            copy_fail=-1; normal(0,1);
        end
        for(integer n=0;n<20;n+=GROUP_HEADS) begin
            clear_all(); attn_fail=n; attn_fault=1<<(n%6);
            start(0,0,0,Q,K,V,Y); finish(4,10,n+GROUP_HEADS,0);
            // Needs-clear wins even when the next descriptor is malformed.
            start(0,63,8191,40'hfffffffff0,K,V,Y); finish(8,0,0,0);
            attn_fail=-1; clear_all(); normal(0,0);
        end
        clear_all(); start(0,0,0,Q,K,V,Y); wait(copy_pending>0); reset_all();
        start(0,0,1,Q,K,V,Y); finish(2,0,0,2); normal(0,0);
        start(0,0,1,Q,K,V,Q); wait(attn_pending>0); reset_all();
        start(0,0,1,Q,K,V,Y); finish(2,0,0,2); normal(0,0);
        $display("PASS: %0d multihead commands, all layers/positions, engine descriptors, faults, aliases and reset",commands);
        $finish;
    end
endmodule
