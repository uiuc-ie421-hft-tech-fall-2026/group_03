`timescale 1ns / 1ps
module fp32_split_mul_tb;
    import bitnet_fp32_pkg::*;
    logic clk=0;
    always #5 clk=~clk;
    logic [95:0] vectors[0:4095];
    logic [31:0] a=0,b=0,rounded_expected;
    fp32_mul_split_t split_q;
    fp32_partial_t finished_q,expected;
    integer cases;
    always_ff @(posedge clk) begin
        split_q<=fp32_split_mul_partial(a,b);
        finished_q<=fp32_finish_split_mul(split_q);
    end
    initial begin
        if(!$value$plusargs("CASES=%d",cases) || cases>4096) $fatal(1,"Missing/oversized multiply cases");
        $readmemh("vectors.hex",vectors,0,cases-1);
        @(negedge clk);
        for(integer index=0;index<cases;index++) begin
            a=vectors[index][31:0]; b=vectors[index][63:32];
            rounded_expected=vectors[index][95:64]; expected=fp32_mul_partial(a,b);
            @(negedge clk);
            a=32'h7fc00000; b=0;
            @(negedge clk);
            if(finished_q!==expected)
                $fatal(1,"Packed partial mismatch case%0d a%h b%h expected%h actual%h",index,vectors[index][31:0],vectors[index][63:32],expected,finished_q);
            if(fp32_round(finished_q)!==rounded_expected)
                $fatal(1,"Rounded multiply mismatch case%0d got%h expected%h",index,fp32_round(finished_q),rounded_expected);
        end
        $display("PASS: %0d registered split multiply cases, complete packed partial equality and NumPy rounded results",cases);
        $finish;
    end
endmodule
