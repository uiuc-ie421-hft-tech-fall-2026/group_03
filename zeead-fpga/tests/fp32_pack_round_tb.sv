`timescale 1ns / 1ps
module fp32_pack_round_tb;
    import bitnet_fp32_pkg::*;
    fp32_shift_round_t shifted;
    logic [24:0] retained_edges[0:15]='{
        25'h0000000,25'h0000001,25'h000001f,25'h0000020,
        25'h00003ff,25'h0000400,25'h0007fff,25'h0008000,
        25'h00fffff,25'h0100000,25'h07fffff,25'h0800000,
        25'h0ffffff,25'h1000000,25'h1fffffe,25'h1ffffff};
    logic [31:0] random_state=32'h6172513;
    integer cases=0;
    task automatic check;
        logic [31:0] baseline, candidate;
        begin
            baseline=bitnet_fp32_baseline_pkg::fp32_pack_round(
                bitnet_fp32_baseline_pkg::fp32_shift_round_t'(shifted));
            candidate=fp32_pack_round(shifted);
            if(candidate!==baseline)
                $fatal(1,"Pack mismatch case%0d input%h baseline%h candidate%h",cases,shifted,baseline,candidate);
            cases++;
        end
    endtask
    function automatic logic [31:0] next_random(input logic [31:0] state);
        logic [31:0] value;
        begin
            value=state ^ (state<<13);
            value=value ^ (value>>17);
            next_random=value ^ (value<<5);
        end
    endfunction
    initial begin
        // All 8192 exponent encodings, increment/sign and both bypass flags.
        for(integer exponent=0;exponent<8192;exponent++) begin
            for(integer edge_index=0;edge_index<16;edge_index++) begin
                for(integer controls=0;controls<16;controls++) begin
                    shifted.exponent=13'(exponent);
                    shifted.retained=retained_edges[edge_index];
                    {shifted.special,shifted.subnormal,shifted.sign,shifted.increment}=4'(controls);
                    shifted.value=32'h81234567 ^ (32'(exponent)<<13) ^ 32'(edge_index);
                    check();
                end
            end
        end
        // Randomize every packed field, including arbitrary bypass literals.
        for(integer index=0;index<4096;index++) begin
            random_state=next_random(random_state); shifted.value=random_state;
            random_state=next_random(random_state);
            shifted.retained=random_state[24:0];
            {shifted.special,shifted.subnormal,shifted.sign,shifted.increment}=random_state[28:25];
            random_state=next_random(random_state); shifted.exponent=random_state[12:0];
            check();
        end
        $display("PASS: %0d exact original/candidate pack cases, exhaustive 13-bit exponents and bounded full-record random cases",cases);
        $finish;
    end
endmodule
