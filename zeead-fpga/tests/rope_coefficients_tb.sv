`timescale 1ns / 1ps
module rope_coefficients_tb;
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0;
    logic [11:0] in_position=0;
    logic [5:0] in_dimension=0;
    logic [15:0] out_cos,out_sin;
    rope_coefficients dut(.*);
    logic [31:0] expected[0:262143];
    integer sent=0,received=0,cycles=0;
    logic fire=0,stalled=0,active=1;
    logic [31:0] held,rng=32'h89abcdef;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<11;
            if (!in_valid || fire) begin
                in_valid=sent<262144 && rng[7:4]<12;
                in_position=12'(sent>>6); in_dimension=6'(sent);
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>20000000) $fatal(1,"Coefficient simulation timeout");
        if (!resetn) begin fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || {out_sin,out_cos}!==held)) $fatal(1,"Unstable stalled coefficient");
            stalled=out_valid&&!out_ready; held={out_sin,out_cos};
            fire=in_valid&&in_ready;
            if (fire) sent++;
            if (out_valid&&out_ready) begin
                if (received>=sent || {out_sin,out_cos}!==expected[received])
                    $fatal(1,"Coefficient mismatch position=%0d dimension=%0d got=%h expected=%h",
                        received>>6,received%64,{out_sin,out_cos},expected[received]);
                received++;
            end
        end
    end
    initial begin
        $readmemh("coefficients.hex",expected);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(received==262144); @(negedge clk); #1;
        active=0; in_valid=1; out_ready=0; in_position=4095; in_dimension=0;
        // Reset during a rotation, then submit a fresh request.
        repeat(25) @(negedge clk); #1;
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid || in_ready) $fatal(1,"Coefficient reset failed");
        resetn=1; in_valid=1; in_position=0; in_dimension=63;
        @(negedge clk); #1; in_valid=0;
        repeat(70) @(negedge clk); #1;
        if (!out_valid || out_cos!=16'h3f80 || out_sin!=0) $fatal(1,"Coefficient reset recovery failed");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid) $fatal(1,"Blocked output survived reset");
        $display("PASS: all 262144 position/dimension coefficients, backpressure and reset");
        $finish;
    end
endmodule
