`timescale 1ns / 1ps
// LATCH_DECODER_FAULT=1 (default 0): also check that a decoder error is left
// un-acked (decoder done held) until the next command acks it.
module generation_controller_tb #(parameter integer CONTEXT=4096, PIPELINED_APPEND=1, LATCH_DECODER_FAULT=0);
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,append_valid=0,cmd_valid=0,cmd_clear=0,ack=0,output_ready=0;
    logic [31:0] append_token=0;
    logic [12:0] cmd_limit=0;
    wire append_ready,cmd_ready,busy,done,faulted,output_valid;
    wire [3:0] errors; wire [2:0] stop_reason;
    wire [12:0] append_position,processing_position,prompt_boundary,generated_count;
    wire [31:0] cycles,output_token;
    wire dec_cmd_valid,dec_clear,dec_ack,head_cmd_valid,head_ack;
    wire [31:0] dec_token; wire [12:0] dec_position;
    wire [39:0] head_hidden_addr;
    logic dec_done=0,dec_error=0,head_done=0,head_error=0;
    logic [12:0] dec_prefix=0; logic [31:0] head_token=0;
    integer tick=0,ddelay=0,hdelay=0,dec_calls=0,head_calls=0;
    integer expected[0:CONTEXT-1],expected_outputs[0:CONTEXT-1];
    integer model_append=0,model_process=0,produced=0,consumed=0,checks=0;
    logic pending_clear;
    integer mode=0,forced_token=0;
    logic held=0; logic [31:0] held_token;
    wire dec_cmd_ready=ddelay==0 && tick%3!=0;
    wire head_cmd_ready=hdelay==0 && tick%5!=0;
    generation_controller #(.CONTEXT(CONTEXT),.OUTPUT_DEPTH(2),.LATCH_DECODER_FAULT(LATCH_DECODER_FAULT)) dut(.*,
        .dec_result_addr(40'h859165000));
    if(PIPELINED_APPEND) begin : append_write_exclusion
        always @(posedge clk)
            if(resetn && dut.append_write_valid && dut.push)
                $fatal(1,"External append RAM write overlapped generated push");
    end
    always @(posedge clk) begin
        tick<=tick+1;
        if(!resetn) begin
            held<=0;
            ddelay<=0;hdelay<=0;dec_done<=0;head_done<=0;dec_error<=0;head_error<=0;
            dec_prefix<=0;dec_calls=0;head_calls=0;model_append=0;model_process=0;produced=0;consumed=0;
        end else begin
            if(held && output_token!=held_token && !dut.clear_commit) $fatal(1,"Output changed under backpressure");
            held<=output_valid && !output_ready && !dut.clear_commit;
            held_token<=output_token;
            if(dut.output_count>2 || (dut.push && dut.output_count==2)) $fatal(1,"Output overflow");
            if(dec_ack) dec_done<=0;
            if(head_ack) head_done<=0;
            if(dec_cmd_valid && dec_cmd_ready) begin
                if(!busy || ddelay || hdelay) $fatal(1,"Decoder ownership");
                if(!dec_clear && (dec_token!=expected[model_process] || dec_position!=model_process))
                    $fatal(1,"Wrong decoder descriptor pos=%0d/%0d token=%0d/%0d",dec_position,model_process,dec_token,expected[model_process]);
                pending_clear<=dec_clear;ddelay<=4;dec_error<=0;
            end
            if(ddelay>0) begin
                ddelay<=ddelay-1;
                if(ddelay==1) begin
                    dec_done<=1;dec_error<=mode==1;
                    if(mode!=1) begin
                        if(pending_clear) begin model_process=0;model_append=0;produced=0;consumed=0;dec_prefix<=0; end
                        else begin model_process++;dec_calls++;dec_prefix<=model_process+(mode==3 ? 1:0); end
                    end
                end
            end
            if(head_cmd_valid && head_cmd_ready) begin
                if(!busy || ddelay || hdelay || head_hidden_addr!=40'h859165000) $fatal(1,"Head descriptor/ownership");
                hdelay<=5;head_error<=0;
            end
            if(hdelay>0) begin
                hdelay<=hdelay-1;
                if(hdelay==1) begin
                    head_token<=forced_token ? forced_token : 1000+head_calls;
                    head_done<=1;head_error<=mode==2;
                    if(mode!=2 && forced_token<128256) begin
                        expected[model_append]=forced_token ? forced_token : 1000+head_calls;
                        expected_outputs[produced]=expected[model_append];model_append++;produced++;
                    end
                    head_calls++;
                end
            end
            if(output_valid && output_ready) begin
                if(consumed>=produced || output_token!=expected_outputs[consumed]) $fatal(1,"Output order/token");
                consumed++;
            end
            if(append_position>CONTEXT || processing_position>append_position) $fatal(1,"Cursor invariant");
        end
    end
    task automatic reset;
        @(negedge clk);resetn=0;append_valid=0;cmd_valid=0;ack=0;output_ready=0;mode=0;forced_token=0;
        repeat(4) @(negedge clk);resetn=1;repeat(2) @(negedge clk);
    endtask
    task automatic append(input integer token);
        @(negedge clk);append_token=token;append_valid=1;
        #1;if(!append_ready) $fatal(1,"Append unexpectedly blocked");
        expected[model_append]=token;model_append++;
        @(negedge clk);append_valid=0;
    endtask
    task automatic start(input integer limit,input logic clear);
        @(negedge clk);cmd_limit=limit;cmd_clear=clear;cmd_valid=1;
        @(negedge clk);cmd_valid=0;
    endtask
    task automatic finish;
        integer timeout;
        timeout=0;
        while(!done) begin @(negedge clk);timeout++;if(timeout>100000) $fatal(1,"Completion timeout");end
        if(busy) $fatal(1,"Done while busy");checks++;
    endtask
    task automatic drain;
        output_ready=1;repeat(8) @(negedge clk);
        if(output_valid || consumed!=produced) $fatal(1,"Undrained outputs");
    endtask
    initial begin
        reset();append(10);append(11);append(12);start(4,0);
        wait(head_calls==2);repeat(100) @(negedge clk);
        if(!busy || head_calls!=2 || append_position!=5 || processing_position!=5 || append_ready) $fatal(1,"FIFO backpressure");
        start(1,1);ack=1;repeat(3) @(negedge clk);ack=0;
        if(!busy || done || generated_count!=2) $fatal(1,"Busy command/ACK changed operation");
        drain();finish();drain();
        if(errors || stop_reason!=2 || generated_count!=4 || dec_calls!=6 || append_position!=7 || processing_position!=6) $fatal(1,"First turn");
        append(20);append(21);start(2,0);finish();drain();
        if(errors || generated_count!=2 || append_position!=11 || processing_position!=10 || dec_calls!=10) $fatal(1,"Retained last token/multi-turn");
        start(0,1);finish();
        if(faulted || errors || append_position || processing_position || output_valid) $fatal(1,"Clear state");
        append(7);forced_token=128009;start(9,0);finish();
        if(stop_reason!=1 || generated_count!=1 || processing_position!=1 || append_position!=2) $fatal(1,"EOS");
        // A clear may discard terminal output; output pop is disabled here.
        output_ready=0;start(0,1);finish();if(output_valid) $fatal(1,"Clear output");
        start(1,0);finish();if(errors!=1 || busy) $fatal(1,"Empty prompt accepted");
        reset();append(1);start(0,0);finish();if(errors!=1 || dec_calls) $fatal(1,"Zero limit accepted");
        append_token=128256;#1;if(append_ready) $fatal(1,"Invalid append accepted");
        for(integer fault=1;fault<=3;fault++) begin
            reset();append(4);mode=fault;start(2,0);finish();
            if(!faulted || stop_reason!=4 || output_valid || !errors) $fatal(1,"Fault not propagated");
            if(LATCH_DECODER_FAULT && (dec_done!==(fault==1) || dec_error!==(fault==1)))
                $fatal(1,"Decoder fault %0d: decoder done=%0d error=%0d after the fault (held only for a decoder error)",fault,dec_done,dec_error);
            mode=0;start(0,1);finish();if(faulted || errors || append_position) $fatal(1,"Fault clear failed");
        end
        reset();append(2);forced_token=128256;start(1,0);finish();
        if(!faulted || errors!=4 || output_valid) $fatal(1,"Invalid selected token");
        reset();append(6);forced_token=128001;start(1,0);finish();
        if(stop_reason!=1 || !output_valid || append_ready) $fatal(1,"EOS/output ownership");
        start(1,0);finish();if(errors!=1 || !output_valid) $fatal(1,"Start discarded pending output");
        mode=1;start(0,1);finish();
        if(!faulted || !output_valid || append_position!=2) $fatal(1,"Failed clear discarded context/output");
        if(LATCH_DECODER_FAULT && !dec_done) $fatal(1,"Failed clear: decoder error acked before the next command");
        mode=0;start(0,1);finish();if(faulted || output_valid || append_position) $fatal(1,"Clear recovery");
        if(LATCH_DECODER_FAULT && dec_done) $fatal(1,"Clear recovery left the decoder un-acked");
        // One append per clock, then start on the very next clock while the
        // final accepted token is still waiting for its BRAM write.
        reset();
        @(negedge clk); append_valid=1;
        for(integer i=0;i<8;i++) begin
            append_token=200+i;
            #1;if(!append_ready) $fatal(1,"Consecutive append blocked");
            expected[model_append]=append_token;model_append++;
            @(negedge clk);
        end
        append_valid=0;cmd_limit=1;cmd_clear=0;cmd_valid=1;
        @(negedge clk);cmd_valid=0;
        finish();drain();
        if(errors || dec_calls!=8 || processing_position!=8 || append_position!=9)
            $fatal(1,"Immediate start after append lost final token");
        // Establish a known BRAM word, then reset with a different append to
        // that address still pending. Reset must cancel its delayed write.
        reset();append(21);append(22);reset();append(31);append(32);
        resetn=0;repeat(4) @(negedge clk);
        if($test$plusargs("CHECK_APPEND_PIPELINE") && dut.tokens[1]!==17'd22)
            $fatal(1,"Reset committed a pending append write");
        resetn=1;repeat(2) @(negedge clk);
        append(8);output_ready=1;start(1,0);finish();drain();
        if(errors) $fatal(1,"Pending-write reset recovery");
        reset();for(integer i=0;i<CONTEXT-1;i++) append(i%100);
        output_ready=1;start(5,0);finish();drain();
        if(stop_reason!=3 || append_position!=CONTEXT || processing_position!=CONTEXT-1 || generated_count!=1 || dec_calls!=CONTEXT-1) $fatal(1,"Context capacity/wrap");
        if(append_ready) $fatal(1,"Full append accepted");start(1,0);finish();if(errors!=1) $fatal(1,"Full generation accepted");
        reset();append(9);start(1,0);wait(ddelay>0);reset();
        if(busy || done || output_valid || append_position) $fatal(1,"Joint active reset");
        append(8);output_ready=1;start(1,0);finish();drain();if(errors) $fatal(1,"Reset recovery");
        reset();append(8);start(1,0);wait(hdelay>0);reset();
        if(busy || done || output_valid || append_position) $fatal(1,"Head active joint reset");
        $display("PASS: %0d generation commands; multi-turn, stalls, errors, full %0d context and reset",checks,CONTEXT);$finish;
    end
    initial begin #20000000;$fatal(1,"Watchdog");end
endmodule
