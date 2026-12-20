`timescale 1ns / 1ps
module bf16_mul_partial_tb;
    import bitnet_fp32_pkg::*;
    integer checked=0;
    logic [15:0] a,b;
    fp32_partial_t reference,actual;

    task automatic compare(input logic [15:0] x,y);
        begin
            reference=fp32_mul_partial({x,16'd0},{y,16'd0});
            actual=bf16_mul_partial(x,y);
            if (actual !== reference)
                $fatal(1,"BF16 product mismatch a=%h b=%h actual=%h reference=%h",
                       x,y,actual,reference);
            checked=checked+1;
        end
    endtask

    initial begin
        // Every 8-bit significand pair in normal and subnormal combinations.
        // Normal inputs use 0x80..0xff; subnormals use 0x00..0x7f.
        for (integer mode_a=0;mode_a<2;mode_a++)
            for (integer mode_b=0;mode_b<2;mode_b++)
                for (integer sig_a=0;sig_a<128;sig_a++)
                    for (integer sig_b=0;sig_b<128;sig_b++) begin
                        a={1'b0,mode_a ? 8'd127 : 8'd0,7'(sig_a)};
                        b={1'b0,mode_b ? 8'd127 : 8'd0,7'(sig_b)};
                        compare(a,b);
                    end
        // Zero signs, infinities, quiet/signaling NaNs, and finite boundaries.
        for (integer i=0;i<16;i++)
            for (integer j=0;j<16;j++) begin
                case(i)
                    0:a=16'h0000; 1:a=16'h8000; 2:a=16'h0001; 3:a=16'h007f;
                    4:a=16'h0080; 5:a=16'h8080; 6:a=16'h3f80; 7:a=16'hbf80;
                    8:a=16'h7f7f; 9:a=16'hff7f; 10:a=16'h7f80; 11:a=16'hff80;
                    12:a=16'h7f81; 13:a=16'hff81; 14:a=16'h7fc0; default:a=16'hffc0;
                endcase
                case(j)
                    0:b=16'h0000; 1:b=16'h8000; 2:b=16'h0001; 3:b=16'h007f;
                    4:b=16'h0080; 5:b=16'h8080; 6:b=16'h3f80; 7:b=16'hbf80;
                    8:b=16'h7f7f; 9:b=16'hff7f; 10:b=16'h7f80; 11:b=16'hff80;
                    12:b=16'h7f81; 13:b=16'hff81; 14:b=16'h7fc0; default:b=16'hffc0;
                endcase
                compare(a,b);
            end
        for (integer k=0;k<20000;k++)
            compare(16'($urandom),16'($urandom));
        $display("PASS: %0d exact BF16 partial-product comparisons",checked);
        $finish;
    end
endmodule
