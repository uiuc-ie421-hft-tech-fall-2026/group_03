`timescale 1ns / 1ps
module kv_cache_controller_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [1:0] cmd_op=0;
    logic [5:0] cmd_layer=0,cmd_q_head=0;
    logic [12:0] cmd_position=0;
    logic [39:0] cmd_k_addr,cmd_v_addr;
    logic [2:0] errors;
    logic [6:0] copy_errors;
    logic [3:0] completed_copies;
    logic [31:0] cycles;
    logic lookup_valid;
    logic [39:0] lookup_k_addr,lookup_v_addr;
    logic [12:0] lookup_tokens;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done=0;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    logic [6:0] copy_result_errors=0;
    kv_cache_controller dut(.*);

    localparam logic [39:0] DDR=40'h800000000,CACHE=DDR+1076318208;
    localparam logic [39:0] LIMIT=40'h880000000,CACHE_END=CACHE+314572800;
    localparam logic [39:0] K=CACHE_END+4096,V=CACHE_END+8192;
    integer ticks=0,commands=0,issued=0,pending=0,fail_at=-1;
    integer expected_layer,expected_position;
    logic [39:0] expected_k,expected_v;
    logic [6:0] injected_error=7'h40;
    logic block_ready=0,held=0;
    logic [39:0] held_src,held_dst;
    logic [15:0] held_length;
    assign copy_cmd_ready=resetn && !block_ready && pending==0 && ticks%5!=0;
    // Independent row-major address oracle: [layer, K/V, head, position, dim].
    function automatic logic [39:0] destination(input integer l,kind,h,p);
        destination=CACHE+(((l*2+kind)*5+h)*4096+p)*256;
    endfunction
    always @(posedge clk) begin
        ticks++;
        if(ticks>2000000) $fatal(1,"Cache controller timeout");
        if(!resetn) begin
            copy_done<=0; copy_result_errors<=0; pending<=0; held<=0;
        end else begin
            if(held && (!copy_cmd_valid || copy_src_addr!==held_src ||
                        copy_dst_addr!==held_dst || copy_length!==held_length))
                $fatal(1,"Copy descriptor changed under backpressure");
            held<=copy_cmd_valid && !copy_cmd_ready;
            held_src<=copy_src_addr; held_dst<=copy_dst_addr; held_length<=copy_length;
            if(copy_ack) begin
                if(pending) $fatal(1,"ACK before copy engine drained");
                copy_done<=0; copy_result_errors<=0;
            end
            if(pending>0) begin
                pending<=pending-1;
                if(pending==1) begin
                    copy_done<=1;
                    copy_result_errors<=(issued-1==fail_at) ? injected_error : 0;
                end
            end
            if(copy_cmd_valid && copy_cmd_ready) begin
                if(copy_done || pending || issued>=10 || copy_length!=128 ||
                   copy_src_addr!==((issued<5 ? expected_k : expected_v)+(issued%5)*256) ||
                   copy_dst_addr!==destination(expected_layer,issued/5,issued%5,expected_position))
                    $fatal(1,"Bad cache copy descriptor layer=%0d pos=%0d ordinal=%0d src=%h dst=%h",
                           expected_layer,expected_position,issued,copy_src_addr,copy_dst_addr);
                issued++;
                pending<=2+ticks%7;
            end
        end
    end

    task automatic reset_all;
        @(negedge clk); resetn=0; cmd_valid=0; ack=0;
        repeat(3) @(negedge clk);
        #1; resetn=1; block_ready=0;
        @(negedge clk); #1;
        if(!cmd_ready || busy || done || lookup_valid || errors || copy_errors || copy_done)
            $fatal(1,"Bad cache reset status");
    endtask
    task automatic start(input integer op,l,p,h,input logic [39:0] k,v);
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Controller not ready");
        cmd_op=op; cmd_layer=l; cmd_position=p; cmd_q_head=h; cmd_k_addr=k; cmd_v_addr=v;
        expected_layer=l; expected_position=p; expected_k=k; expected_v=v; issued=0;
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        // Submitted fields are deliberately changed before any copy is issued.
        cmd_op=3; cmd_layer=63; cmd_q_head=63; cmd_position=8191;
        cmd_k_addr='1; cmd_v_addr='1;
    endtask
    task automatic finish(input integer error,copy_count);
        wait(done); @(negedge clk); #1;
        if(busy || !cmd_ready || errors!==error[2:0] || issued!=copy_count ||
           completed_copies!=copy_count || copy_done || pending || copy_cmd_valid || copy_ack)
            $fatal(1,"Cache completion mismatch error=%h expected=%h issued=%0d complete=%0d",
                   errors,error,issued,completed_copies);
        if((error==4 && copy_errors!==injected_error) || (error!=4 && copy_errors))
            $fatal(1,"Copy error was not retained");
        if(copy_count && cycles<copy_count*4) $fatal(1,"Invalid cache cycle count");
        commands++;
        // Every other command starts without ACK to check stale completion.
        if(commands%2==0) begin
            repeat(3) @(negedge clk);
            if(!done || errors!==error[2:0]) $fatal(1,"Completion did not hold");
            ack=1; @(negedge clk); #1; ack=0;
            if(done || errors || copy_errors || lookup_valid) $fatal(1,"ACK did not clear status");
        end
    endtask
    task automatic append(input integer l,p);
        start(0,l,p,0,K,V); finish(0,10);
    endtask
    task automatic lookup(input integer l,p,h,error);
        start(1,l,p,h,0,0);
        // Inspect held lookup outputs before optional ACK in finish.
        if(error==0) begin
            if(!done || !lookup_valid || lookup_tokens!=p+1 ||
               lookup_k_addr!==destination(l,0,h/4,0) || lookup_v_addr!==destination(l,1,h/4,0))
                $fatal(1,"Lookup mapping/prefix mismatch layer=%0d pos=%0d head=%0d",l,p,h);
        end else if(lookup_valid || lookup_tokens || lookup_k_addr || lookup_v_addr)
            $fatal(1,"Rejected lookup exposed stale result");
        finish(error,0);
    endtask
    task automatic reject_append(input integer l,p,error,input logic [39:0] k,v);
        start(0,l,p,0,k,v); finish(error,0);
    endtask
    initial begin
        reset_all();
        for(integer l=0;l<30;l++) lookup(l,0,0,2);
        // Cover every layer and all 20-to-5 grouped-query mappings.
        for(integer l=0;l<($test$plusargs("BOUNDED") ? 2 : 30);l++) begin
            append(l,0);
            for(integer h=0;h<20;h++) lookup(l,0,h,0);
            lookup(l,1,0,2);
            reject_append(l,0,2,K,V); reject_append(l,2,2,K,V);
        end
        if($test$plusargs("BOUNDED")) begin
            append(29,0);
            for(integer h=0;h<20;h++) lookup(29,0,h,0);
        end
        // Full mode exhausts positions; bounded mode still checks the 4096 limit.
        for(integer p=1;p<($test$plusargs("BOUNDED") ? 4 : 4096);p++) begin append(29,p); lookup(29,p,p%20,0); end
        if(!$test$plusargs("BOUNDED"))
            for(integer h=0;h<20;h++) lookup(29,4095,h,0);
        lookup(29,0,19,0); lookup(0,0,19,0); lookup(0,1,0,2);
        reject_append(29,4095,2,K,V); reject_append(29,4096,1,K,V);
        lookup(29,4096,0,1); lookup(29,8191,0,1);
        lookup(30,0,0,1); lookup(63,0,0,1);
        lookup(0,0,20,1); lookup(0,0,63,1);
        reject_append(30,0,1,K,V); reject_append(63,0,1,K,V);
        reject_append(0,8191,1,K,V);
        reject_append(0,1,1,K+1,V); reject_append(0,1,1,K,V+1);
        reject_append(0,1,1,DDR-16,V); reject_append(0,1,1,K,DDR-16);
        reject_append(0,1,1,LIMIT-16,V); reject_append(0,1,1,K,LIMIT-16);
        reject_append(0,1,1,40'hfffffffff0,V);
        reject_append(0,1,1,CACHE,V); reject_append(0,1,1,K,CACHE);
        reject_append(0,1,1,CACHE-1264,V); reject_append(0,1,1,K,CACHE_END-16);
        start(3,0,0,0,K,V); finish(1,0);
        // Valid exact endpoints and read-only source aliasing.
        start(0,0,1,63,DDR,CACHE-1280); finish(0,10);
        start(0,0,2,63,LIMIT-1280,LIMIT-1280); finish(0,10);
        lookup(0,2,19,0);
        // Clear invalidates all layers without issuing memory traffic.
        start(2,63,8191,63,0,0); finish(0,0);
        for(integer l=0;l<30;l++) lookup(l,0,19,2);
        // Each possible failing head must leave the old committed prefix intact.
        for(integer failure=0;failure<10;failure++) begin
            start(2,0,0,0,0,0); finish(0,0);
            fail_at=-1; append(3,0);
            fail_at=failure; injected_error=1<<(failure%7);
            start(0,3,1,0,K,V); finish(4,failure+1);
            lookup(3,0,19,0); lookup(3,1,19,2);
            fail_at=-1; append(3,1); lookup(3,1,19,0);
        end
        // Reset while blocked on descriptor acceptance, then while a copy runs.
        start(2,0,0,0,0,0); finish(0,0);
        block_ready=1; start(0,0,0,0,K,V); wait(copy_cmd_valid);
        repeat(6) @(negedge clk);
        if(cmd_ready || done) $fatal(1,"Busy cache accepted another command");
        reset_all(); lookup(0,0,0,2); append(0,0);
        start(0,0,1,0,K,V); wait(pending>0); reset_all();
        for(integer l=0;l<30;l++) lookup(l,0,0,2);
        append(0,0); lookup(0,0,0,0);
        $display("PASS: %0d cache commands, all layers/heads/positions, transactional failures, bounds, clear and reset",commands);
        $finish;
    end
endmodule
