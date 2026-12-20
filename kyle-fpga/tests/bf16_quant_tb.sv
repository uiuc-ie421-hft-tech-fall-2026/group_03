`timescale 1ns / 1ps
module bf16_quant_tb #(parameter integer PARAMS=0);
    logic clk=0;
    always #5 clk=~clk;
    logic resetn=0,in_valid=0,in_ready,out_valid,out_ready=0;
    logic [57:0] inputs=0;
    logic [49:0] outputs;
    if (PARAMS) begin : params
        bf16_quant_params dut(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_ready(in_ready),
            .in_maximum(inputs[14:0]),.out_valid(out_valid),.out_ready(out_ready),
            .out_scale(outputs[31:0]),.out_shift(outputs[40:32]),.out_bank(outputs[48:41]),.out_error(outputs[49]));
    end else begin : element
        assign outputs[49:26]=0;
        bf16_quant_element dut(.clk(clk),.resetn(resetn),.in_valid(in_valid),.in_ready(in_ready),
            .in_value(inputs[15:0]),.in_scale(inputs[47:16]),.in_bank(inputs[55:48]),
            .in_last(inputs[56]),.in_error(inputs[57]),.out_valid(out_valid),.out_ready(out_ready),
            .out_coefficient(outputs[15:0]),.out_q(outputs[23:16]),.out_last(outputs[24]),.out_error(outputs[25]));
    end
    logic [107:0] vectors[0:2499999];
    integer count,source_index=0,result_index=0,cycles=0;
    logic source_fire=0,stalled=0,active=1;
    logic [49:0] held;
    logic [31:0] rng=32'hbf162605;
    always @(negedge clk) begin
        if (!resetn) begin in_valid=0; out_ready=0; end
        else if (active) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            out_ready=rng[3:0]<11;
            if (!in_valid || source_fire) begin
                in_valid=source_index<count && rng[7:4]<12;
                if (source_index<count) inputs=vectors[source_index][57:0];
            end
        end
    end
    always @(posedge clk) begin
        cycles++;
        if (cycles>5000000) $fatal(1,"Quantizer test timeout");
        if (!resetn) begin source_fire=0; stalled=0; end
        else if (active) begin
            if (stalled && (!out_valid || outputs!==held)) $fatal(1,"Quantizer changed under backpressure");
            stalled=out_valid&&!out_ready; held=outputs;
            source_fire=in_valid&&in_ready;
            if (source_fire) source_index++;
            if (out_valid&&out_ready) begin
                if (result_index>=source_index || outputs!==vectors[result_index][107:58])
                    $fatal(1,"Quantizer mismatch case %0d input=%h got=%h expected=%h",result_index,
                        vectors[result_index][57:0],outputs,vectors[result_index][107:58]);
                result_index++;
            end
        end
    end
    initial begin
        if (!$value$plusargs("CASES=%d",count) || count>2500000) $fatal(1,"Missing/oversized vectors");
        $readmemh("quant_vectors.hex",vectors,0,count-1);
        repeat(3) @(negedge clk); #1; resetn=1;
        wait(result_index==count); @(negedge clk); #1;
        if (source_index!=count || out_valid) $fatal(1,"Undrained quantizer");
        active=0; out_ready=0; in_valid=1; inputs=vectors[123][57:0];
        repeat(6) @(negedge clk); #1;
        if (!PARAMS && out_valid) $fatal(1,"Quantizer operand-stage latency was not seven cycles");
        if (!PARAMS) begin @(negedge clk); #1; end
        in_valid=0;
        if (!out_valid || in_ready || outputs!==vectors[123][107:58]) $fatal(1,"Quantizer reset setup failed");
        resetn=0; repeat(3) @(negedge clk); #1;
        if (out_valid || in_ready) $fatal(1,"Quantizer reset failed");
        resetn=1; in_valid=1; inputs=vectors[127][57:0];
        @(negedge clk); #1; in_valid=0;
        repeat(PARAMS ? 6 : 5) @(negedge clk); #1;
        if (!PARAMS) begin
            if (out_valid) $fatal(1,"Quantizer reset recovery latency was not seven cycles");
            @(negedge clk); #1;
        end
        if (!out_valid || outputs!==vectors[127][107:58]) $fatal(1,"Quantizer reset recovery failed");
        if (!PARAMS) begin
            out_ready=1;
            @(negedge clk); #1;
            if (out_valid) $fatal(1,"Quantizer recovery output did not drain");
            for (int c=0;c<24;c++) begin
                if (c!=0) begin @(negedge clk); #1; end
                if (out_valid !== (c>=7 && c<23)) $fatal(1,"Quantizer continuous latency cycle %0d",c);
                if (c>=7 && c<23 && outputs!==vectors[200+c-7][107:58])
                    $fatal(1,"Quantizer continuous output order cycle %0d",c);
                if (c<16) begin
                    if (!in_ready) $fatal(1,"Quantizer lost one-per-cycle input cadence");
                    in_valid=1; inputs=vectors[200+c][57:0];
                end else in_valid=0;
            end
        end
        $display("PASS: %0d quantizer cases, params=%0d, backpressure, tags and full-pipeline reset",count,PARAMS);
        $finish;
    end
endmodule
