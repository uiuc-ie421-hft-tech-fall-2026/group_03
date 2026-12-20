`timescale 1ns / 1ps
module quantized_activation_fanout_tb;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [3:0] cmd_enable=0,cancel_mask=0,out_valid,out_ready=0;
    logic [127:0] in_data=0,out_data;
    logic in_valid=0,in_last=0,in_ready,out_last;
    integer received[4],sent=0,checks=0;
    logic [3:0] previous_stalled=0;
    logic [127:0] previous_data;
    logic previous_last;
    logic [31:0] rng=32'h739abcde;
    always #5 clk=~clk;
    quantized_activation_fanout dut(.*);
    always @(posedge clk) if(resetn) begin
        if(in_valid && in_ready) sent++;
        for(integer p=0;p<4;p++) begin
            if(previous_stalled[p] && !cancel_mask[p]) begin
                if(!out_valid[p] || out_data!==previous_data || out_last!==previous_last)
                    $fatal(1,"Pending healthy lane changed under stall");
            end
            if(out_valid[p] && out_ready[p]) begin
                if(!cmd_enable[p] || cancel_mask[p]) $fatal(1,"Inactive lane received data");
                if(out_data!==128'(received[p]) || out_last!==(received[p]==16))
                    $fatal(1,"Lost/duplicate/out-of-order coefficient beat lane %0d",p);
                received[p]++;
            end
        end
        previous_stalled=out_valid & ~out_ready;
        previous_data=out_data;previous_last=out_last;
    end else previous_stalled=0;
    initial begin
        repeat(3) @(negedge clk);resetn=1;
        for(integer mask=0;mask<16;mask++) for(integer cancel=0;cancel<16;cancel++) begin
            @(negedge clk);cmd_enable=mask;cancel_mask=0;cmd_valid=1;
            for(integer p=0;p<4;p++) received[p]=0;
            sent=0;
            @(negedge clk);cmd_valid=0;
            for(integer cycle=0;!done;cycle++) begin
                if(cycle>1000) $fatal(1,"Fanout deadlocked");
                rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                out_ready=rng[3:0];
                if(cycle>=12) cancel_mask=cancel;
                in_valid=sent<17;in_data=128'(sent);in_last=sent==16;
                @(negedge clk);
            end
            in_valid=0;
            if(sent!=17 || busy) $fatal(1,"Did not drain full input");
            for(integer p=0;p<4;p++) begin
                if(!mask[p] && received[p]!=0) $fatal(1,"Disabled lane changed");
                if(mask[p] && !cancel[p] && received[p]!=17) $fatal(1,"Healthy lane incomplete");
            end
            repeat(3) @(negedge clk);
            if(!done) $fatal(1,"Done not sticky");
            ack=1;@(negedge clk);ack=0;
            if(done) $fatal(1,"Ack failed");
            checks++;
        end
        // Reset a held beat, then prove the next command starts at beat zero.
        cmd_enable=15;cancel_mask=0;cmd_valid=1;out_ready=0;
        @(negedge clk);cmd_valid=0;in_valid=1;in_data=0;in_last=0;
        @(negedge clk);in_valid=0;resetn=0;
        repeat(3) @(negedge clk);
        if(busy || done || out_valid || in_ready) $fatal(1,"Reset retained transaction");
        resetn=1;cmd_enable=0;cmd_valid=1;
        @(negedge clk);cmd_valid=0;in_valid=1;in_last=1;
        @(negedge clk);in_valid=0;
        wait(done);
        $display("PASS: %0d enable/cancel combinations, independent stalls, exact beat delivery, drain and reset",checks);
        $finish;
    end
    initial begin #5000000; $fatal(1,"Timeout");end
endmodule
