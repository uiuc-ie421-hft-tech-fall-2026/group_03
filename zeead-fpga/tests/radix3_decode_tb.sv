`timescale 1ns / 1ps
module radix3_decode_tb;
    logic clk=0,resetn=0;
    always #5 clk=~clk;
    logic [127:0] in_data;
    logic in_valid=0,in_last=0,in_ready,out_valid,out_last,out_error,out_ready=1;
    wire [159:0] out_codes;
    radix3_decode dut(.*);
    logic [159:0] expected[0:4095];
    logic errors[0:4095],lasts[0:4095];
    integer sent=0,received=0,cycles=0,last_cycle=-1,total=0;
    logic continuous=1,random_ready=0;
    logic held=0,held_last,held_error;
    logic [159:0] held_codes;
    always @(negedge clk) if (random_ready) out_ready=($urandom_range(0,3)!=0);
    always @(posedge clk) begin
        cycles=cycles+1;
        if (!resetn) begin sent=0;received=0;last_cycle=-1;held=0;end
        else begin
            if(held && (!out_valid || out_codes!==held_codes || out_last!==held_last || out_error!==held_error))
                $fatal(1,"Output changed under backpressure");
            held=out_valid && !out_ready;
            if(held) begin held_codes=out_codes;held_last=out_last;held_error=out_error;end
            if (in_valid && in_ready) begin
                errors[sent]=0;
                for (integer lane=0;lane<16;lane++) begin
                    integer value;
                    value=in_data[lane*8+:8];
                    if (value>242) begin errors[sent]=1;value=121;end
                    for (integer digit=0;digit<5;digit++) begin
                        expected[sent][(lane*5+digit)*2+:2]=value%3;
                        value=value/3;
                    end
                end
                lasts[sent]=in_last;sent=sent+1;
            end
            if (out_valid && out_ready) begin
                if (received>=sent || out_codes!==expected[received] ||
                    out_error!==errors[received] || out_last!==lasts[received])
                    $fatal(1,"Decode/ordering/sideband mismatch at beat %0d",received);
                if (continuous && last_cycle!=-1 && cycles!=last_cycle+1)
                    $fatal(1,"Bubble in continuous decode");
                last_cycle=cycles;received=received+1;total=total+1;
            end
        end
    end
    task send(input integer number);
        @(negedge clk);
        for (integer lane=0;lane<16;lane++) in_data[lane*8+:8]=8'(number+lane*17);
        in_last=(number%13==0);in_valid=1;
        @(posedge clk);
        while (!in_ready) @(posedge clk);
    endtask
    task drain;
        @(negedge clk);in_valid=0;
        wait(received==sent);
        repeat(3) @(negedge clk);
    endtask
    initial begin
        repeat(3) @(negedge clk);resetn=1;
        for(integer n=0;n<256;n++) send(n);
        drain();continuous=0;random_ready=1;
        for(integer n=0;n<1024;n++) begin
            send(n*7);
            if(n%5==0) begin @(negedge clk);in_valid=0;repeat(n%3) @(negedge clk);end
        end
        drain();random_ready=0;
        // Reset must discard a valid blocked output without leaking stale data.
        @(negedge clk);out_ready=0;
        send(41);
        @(negedge clk);in_valid=0;
        repeat(4) @(negedge clk);
        if(!out_valid) $fatal(1,"Missing held output");
        resetn=0;repeat(3) @(negedge clk);resetn=1;out_ready=1;
        repeat(3) @(negedge clk);
        if(out_valid) $fatal(1,"Stale output survived reset");
        for(integer n=0;n<256;n++) send(n);
        drain();
        $display("PASS: radix3_decode %0d beats, exhaustive encodings, one beat/clock, stalls and reset",total);
        $finish;
    end
    initial begin #100000; $fatal(1,"Timeout");end
endmodule
