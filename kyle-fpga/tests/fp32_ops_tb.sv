`timescale 1ns / 1ps
// Compare the FP32 add/multiply functions and the iterative divide/square-root
// modules against NumPy results. Each vector line packs the operands, the
// operation selector and the expected bit pattern.
module fp32_ops_tb;
    import bitnet_fp32_pkg::*;
    localparam integer MAX_CASES=6000000;
    logic clk=0, resetn=0;
    always #5 clk=~clk;

    logic [127:0] vectors [0:MAX_CASES-1];
    integer cases, index, failures;
    logic [31:0] a, b, expected, actual;
    logic [1:0] operation;

    logic divide_valid, divide_ready, divide_done;
    logic [31:0] divide_result;
    fp32_divide divider (
        .clk(clk),.resetn(resetn),.in_valid(divide_valid),.in_ready(divide_ready),
        .in_a(a),.in_b(b),.out_valid(divide_done),.out_value(divide_result)
    );
    logic sqrt_valid, sqrt_ready, sqrt_done;
    logic [31:0] sqrt_result;
    fp32_sqrt rooter (
        .clk(clk),.resetn(resetn),.in_valid(sqrt_valid),.in_ready(sqrt_ready),
        .in_value(a),.out_valid(sqrt_done),.out_result(sqrt_result)
    );

    task automatic expect_equal(input [31:0] got, input string label);
        if (got!==expected) begin
            failures=failures+1;
            if (failures<=20)
                $display("FAIL %0d %s a=%08h b=%08h expected=%08h actual=%08h",
                         index,label,a,b,expected,got);
        end
    endtask

    initial begin
        failures=0;
        if (!$value$plusargs("CASES=%d",cases)) $fatal(1,"CASES required");
        if (cases>MAX_CASES) $fatal(1,"Too many cases");
        $readmemh("fp32_vectors.hex",vectors,0,cases-1);
        divide_valid=0; sqrt_valid=0;
        repeat (4) @(posedge clk);
        resetn=1;
        @(posedge clk);
        for (index=0;index<cases;index++) begin
            a=vectors[index][31:0];
            b=vectors[index][63:32];
            expected=vectors[index][95:64];
            operation=vectors[index][97:96];
            case (operation)
                2'd0: begin @(negedge clk); expect_equal(fp32_add(a,b),"add"); expect_equal(fp32_finish_round(fp32_prepare_round(fp32_add_partial(a,b))),"staged add round"); end
                2'd1: begin @(negedge clk); expect_equal(fp32_mul(a,b),"mul"); expect_equal(fp32_finish_round(fp32_prepare_round(fp32_mul_partial(a,b))),"staged multiply round"); end
                2'd2: begin
                    wait (divide_ready);
                    @(posedge clk); divide_valid<=1;
                    @(posedge clk); divide_valid<=0;
                    wait (divide_done);
                    expect_equal(divide_result,"divide");
                    @(posedge clk);
                end
                default: begin
                    wait (sqrt_ready);
                    @(posedge clk); sqrt_valid<=1;
                    @(posedge clk); sqrt_valid<=0;
                    wait (sqrt_done);
                    expect_equal(sqrt_result,"sqrt");
                    @(posedge clk);
                end
            endcase
        end
        // Reset recovery: an in-flight division must not leak into the next one.
        a=32'h40000000; b=32'h40400000; divide_valid<=1;
        @(posedge clk); divide_valid<=0;
        @(posedge clk); @(posedge clk);
        resetn<=0; @(posedge clk); @(posedge clk); resetn<=1;
        @(posedge clk);
        if (divide_done!==0) begin failures=failures+1; $display("FAIL divide survived reset"); end
        expected=32'h3f800000; a=32'h40800000; b=32'h40800000;
        wait (divide_ready); @(posedge clk); divide_valid<=1;
        @(posedge clk); divide_valid<=0; wait (divide_done);
        expect_equal(divide_result,"divide after reset");
        if (failures) $fatal(1,"%0d FP32 mismatches",failures);
        $display("PASS: %0d FP32 cases", cases+1);
        $finish;
    end
endmodule
