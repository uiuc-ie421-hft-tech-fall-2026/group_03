`timescale 1ns / 1ps
module rope_head_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [15:0] cmd_position=0;
    logic [5:0] cmd_heads=0;
    logic [2:0] errors;
    logic [127:0] in_data=0,out_data;
    logic in_valid=0,in_last=0,in_ready,out_valid,out_last,out_ready=0;
    rope_head_engine dut(.*);
    logic [63:0] descriptors[0:255];
    logic [127:0] operands[0:65535],expected[0:65535];
    integer commands,beats,coefficient_requests=0,cache_position=-1;
    always @(posedge clk) if (resetn && dut.generator.in_valid && dut.coeff_ready)
        coefficient_requests++;
    task automatic run_one(input integer index);
        integer base,count,sent,received,cycles,before_requests;
        logic corrupt,stalled;
        logic [2:0] wanted;
        logic [128:0] held;
        begin
            @(negedge clk); #1;
            if (!cmd_ready) $fatal(1,"Engine not ready");
            cmd_position=descriptors[index][15:0]; cmd_heads=descriptors[index][21:16];
            wanted=descriptors[index][26:24]; corrupt=descriptors[index][27];
            base=descriptors[index][63:32]; count=wanted[0] ? 0 : cmd_heads*16;
            sent=0;received=0;cycles=0;stalled=0;before_requests=coefficient_requests;
            ack=1;cmd_valid=1;
            @(negedge clk); #1; ack=0;cmd_valid=0;
            while (!done) begin
                in_valid=sent<count && cycles%7!=2;
                in_data=operands[base+sent];
                in_last=(sent==count-1)^corrupt;
                out_ready=cycles%11<7;
                @(posedge clk);
                if (stalled && (!out_valid || {out_last,out_data}!==held)) $fatal(1,"Head output changed under stall");
                stalled=out_valid&&!out_ready;held={out_last,out_data};
                if (in_valid&&in_ready) sent++;
                if (out_valid&&out_ready) begin
                    if (received>=count || out_data!==expected[base+received] || out_last!=(received==count-1))
                        $fatal(1,"Head mismatch command %0d beat %0d got %h expected %h",index,received,out_data,expected[base+received]);
                    received++;
                end
                cycles++;
                if (cycles>20000) $fatal(1,"Head timeout");
                @(negedge clk); #1;
            end
            in_valid=0;out_ready=0;
            if (busy || errors!==wanted || sent!=count || received!=count)
                $fatal(1,"Head status/count mismatch command %0d errors %h expected %h sent %0d received %0d",index,errors,wanted,sent,received);
            if (!wanted[0]) begin
                if (coefficient_requests-before_requests!=(cache_position==cmd_position ? 0 : 64))
                    $fatal(1,"Coefficient cache miss/hit incorrect");
                cache_position=cmd_position;
            end else if (coefficient_requests!=before_requests) $fatal(1,"Rejected command computed coefficients");
            ack=1;@(negedge clk); #1;ack=0;
            if (done) $fatal(1,"Done did not clear");
            $display("PASS: head command %0d, %0d beats, %0d cycles",index,count,cycles);
        end
    endtask
    initial begin
        if (!$value$plusargs("COMMANDS=%d",commands) || !$value$plusargs("BEATS=%d",beats)) $fatal(1,"Missing counts");
        $readmemh("commands.hex",descriptors,0,commands-1);
        $readmemh("operands.hex",operands,0,beats-1);$readmemh("expected.hex",expected,0,beats-1);
        repeat(3) @(negedge clk); #1;resetn=1;
        for (integer i=0;i<commands;i++) run_one(i);
        // Discard a position calculation in flight and invalidate its cache.
        cmd_position=3000;cmd_heads=1;cmd_valid=1;
        @(negedge clk); #1;cmd_valid=0;
        repeat(25) @(negedge clk); #1;resetn=0;
        repeat(3) @(negedge clk); #1;
        if (busy || done || out_valid || in_ready || cmd_ready) $fatal(1,"Head reset failed");
        resetn=1;cache_position=-1;run_one(0);
        for (integer phase=0;phase<2;phase++) begin
            // Cache hit, then reset either in the rotation pipeline or while
            // a complete output head is held under backpressure.
            cmd_position=0;cmd_heads=1;cmd_valid=1;out_ready=0;
            @(negedge clk); #1;cmd_valid=0;
            for (integer b=0;b<16;b++) begin
                if (!in_ready) $fatal(1,"Reset test expected cached coefficients");
                in_valid=1;in_data=operands[b];in_last=b==15;
                @(negedge clk); #1;
            end
            in_valid=0;
            if (phase==0) repeat(15) @(negedge clk);
            else begin
                wait(out_valid);repeat(5) @(negedge clk);
            end
            #1;resetn=0;repeat(3) @(negedge clk); #1;
            if (busy || done || out_valid || in_ready || cmd_ready) $fatal(1,"Head work survived reset");
            resetn=1;cache_position=-1;run_one(0);
        end
        $display("PASS: %0d RoPE head commands, coefficient caching, stalls, descriptor/marker errors and reset",commands);
        $finish;
    end
endmodule
