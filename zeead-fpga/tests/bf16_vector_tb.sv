`timescale 1ns / 1ps
// Drive the BF16 vector core with descriptors and operand beats prepared on the
// host, comparing every output element. Backpressure and operand-stream delays
// vary per command so the elastic paths are exercised, and selected commands
// deliberately corrupt a stream's last marker or carry a rejected descriptor.
// LANES=0 (default): bf16_vector_core. 1..8: bf16_vector_core_wide with that many
// lanes, and the core's busy cycles are printed.
module bf16_vector_tb #(parameter integer LANES=0);
    localparam integer MAX_BEATS=100000;
    localparam integer MAX_COMMANDS=1000;
    logic clk=0, resetn=0;
    always #5 clk=~clk;

    // op, length, epsilon, a_base, b_base, y_base, errors, delay, corrupt flags
    logic [127:0] descriptors [0:MAX_COMMANDS-1];
    logic [127:0] operands [0:MAX_BEATS-1];
    logic [127:0] expected [0:MAX_BEATS-1];
    integer commands, command, data_failures, check_failures, result_beats;

    logic cmd_valid, cmd_ready, ack, busy, done;
    logic [2:0] cmd_op;
    logic [15:0] cmd_length;
    logic [31:0] cmd_epsilon, out_inverse;
    logic [3:0] errors;
    logic [127:0] a_data, b_data, out_data;
    logic a_valid, a_last, a_ready, b_valid, b_last, b_ready;
    logic out_valid, out_last, out_ready;

    integer a_beat, b_beat, y_beat, a_base, b_base, y_base, beat_count, delay_mode;
    logic running, corrupt_a_last, corrupt_b_last;
    logic [3:0] expected_errors;

    if (LANES==0) begin : narrow
    bf16_vector_core #(.MAX_LEN(6912)) core (
        .clk(clk),.resetn(resetn),.cmd_valid(cmd_valid),.cmd_ready(cmd_ready),
        .cmd_op(cmd_op),.cmd_length(cmd_length),.cmd_epsilon(cmd_epsilon),.ack(ack),
        .busy(busy),.done(done),.errors(errors),.out_inverse(out_inverse),
        .a_data(a_data),.a_valid(a_valid),.a_last(a_last),.a_ready(a_ready),
        .b_data(b_data),.b_valid(b_valid),.b_last(b_last),.b_ready(b_ready),
        .out_data(out_data),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
    end else begin : wide
    bf16_vector_core_wide #(.MAX_LEN(6912),.LANES(LANES)) core (
        .clk(clk),.resetn(resetn),.cmd_valid(cmd_valid),.cmd_ready(cmd_ready),
        .cmd_op(cmd_op),.cmd_length(cmd_length),.cmd_epsilon(cmd_epsilon),.ack(ack),
        .busy(busy),.done(done),.errors(errors),.out_inverse(out_inverse),
        .a_data(a_data),.a_valid(a_valid),.a_last(a_last),.a_ready(a_ready),
        .b_data(b_data),.b_valid(b_valid),.b_last(b_last),.b_ready(b_ready),
        .out_data(out_data),.out_valid(out_valid),.out_last(out_last),.out_ready(out_ready)
    );
    end
    integer busy_cycles=0;
    always @(posedge clk) if (busy) busy_cycles++;

    wire a_take=a_valid && a_ready;
    wire b_take=b_valid && b_ready;
    wire integer a_next=a_beat+(a_take ? 1 : 0);
    wire integer b_next=b_beat+(b_take ? 1 : 0);

    always @(posedge clk) begin
        if (!resetn || !running) begin a_valid<=0; a_last<=0; a_beat<=0; end
        else begin
            if (a_take) a_beat<=a_beat+1;
            if (!a_valid || a_take) begin
                if (a_next<beat_count) begin
                    a_valid<=delay_mode==0 || (($urandom%4)!=0);
                    a_data<=operands[a_base+a_next];
                    a_last<=(a_next==beat_count-1) && !corrupt_a_last;
                end else a_valid<=0;
            end
        end
    end

    always @(posedge clk) begin
        if (!resetn || !running) begin b_valid<=0; b_last<=0; b_beat<=0; end
        else begin
            if (b_take) b_beat<=b_beat+1;
            if (!b_valid || b_take) begin
                if (b_next<beat_count) begin
                    b_valid<=delay_mode==0 || (($urandom%3)!=0);
                    b_data<=operands[b_base+b_next];
                    b_last<=(b_next==beat_count-1) && !corrupt_b_last;
                end else b_valid<=0;
            end
        end
    end

    always @(posedge clk) begin
        if (!resetn) out_ready<=1;
        else out_ready<=delay_mode==0 || (($urandom%3)!=0);
    end

    always @(posedge clk) begin
        if (!resetn || !running) y_beat<=0;
        else if (out_valid && out_ready) begin
            if (out_data!==expected[y_base+y_beat]) begin
                data_failures<=data_failures+1;
                if (data_failures<12)
                    $display("FAIL command %0d op %0d beat %0d of %0d expected=%032h actual=%032h",
                             command,cmd_op,y_beat,beat_count,expected[y_base+y_beat],out_data);
            end
            if (out_last!==(y_beat==beat_count-1)) begin
                data_failures<=data_failures+1;
                if (data_failures<12)
                    $display("FAIL command %0d beat %0d last marker %b",command,y_beat,out_last);
            end
            y_beat<=y_beat+1;
            result_beats<=result_beats+1;
        end
    end

    initial begin
        data_failures=0; check_failures=0; result_beats=0;
        cmd_valid=0; ack=0; running=0;
        corrupt_a_last=0; corrupt_b_last=0; beat_count=0; delay_mode=0;
        a_base=0; b_base=0; y_base=0;
        if (!$value$plusargs("COMMANDS=%d",commands)) $fatal(1,"COMMANDS required");
        $readmemh("descriptors.hex",descriptors,0,commands-1);
        $readmemh("operands.hex",operands);
        $readmemh("expected.hex",expected);
        repeat (4) @(posedge clk);
        resetn=1;
        @(posedge clk);
        for (command=0;command<commands;command++) begin
            cmd_op=descriptors[command][2:0];
            cmd_length=descriptors[command][31:16];
            cmd_epsilon=descriptors[command][63:32];
            a_base=descriptors[command][79:64];
            b_base=descriptors[command][95:80];
            y_base=descriptors[command][111:96];
            expected_errors=descriptors[command][115:112];
            delay_mode=descriptors[command][119:116];
            corrupt_a_last=descriptors[command][120];
            corrupt_b_last=descriptors[command][121];
            beat_count=cmd_length>>3;
            wait (cmd_ready);
            @(posedge clk);
            cmd_valid<=1; running<=1;
            @(posedge clk);
            cmd_valid<=0;
            wait (done);
            @(posedge clk);
            running<=0;
            if (errors!==expected_errors) begin
                check_failures=check_failures+1;
                $display("FAIL command %0d op %0d length %0d errors expected=%b actual=%b",
                         command,cmd_op,cmd_length,expected_errors,errors);
            end
            if (!expected_errors[0] && y_beat!==beat_count) begin
                check_failures=check_failures+1;
                $display("FAIL command %0d produced %0d of %0d beats",command,y_beat,beat_count);
            end
            ack<=1; @(posedge clk); ack<=0; @(posedge clk);
        end
        // Fabric reset must leave no residual command or output state.
        resetn<=0; repeat (3) @(posedge clk); resetn<=1; @(posedge clk);
        if (busy!==0 || out_valid!==0) begin
            check_failures=check_failures+1; $display("FAIL state survived reset");
        end
        if (data_failures || check_failures)
            $fatal(1,"%0d data and %0d check failures",data_failures,check_failures);
        if (LANES!=0) $display("CORE_CYCLES: %0d busy cycles at LANES=%0d",busy_cycles,LANES);
        $display("PASS: %0d commands, %0d result beats", commands, result_beats);
        $finish;
    end
endmodule
