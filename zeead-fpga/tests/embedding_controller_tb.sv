`timescale 1ns / 1ps
module embedding_controller_tb;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    logic [31:0] cmd_token=0;
    logic [39:0] cmd_y_addr=0;
    logic [1:0] errors;
    logic [6:0] copy_errors,copy_result_errors=0;
    logic [31:0] cycles;
    logic copy_cmd_valid,copy_cmd_ready,copy_ack,copy_done=0;
    logic [39:0] copy_src_addr,copy_dst_addr;
    logic [15:0] copy_length;
    embedding_controller dut(.*);
    // Destination window follows the generated scratch map (it moved with the radix-3 image).
    localparam logic [39:0] Y=40'(bitnet_board_pkg::SCRATCH_BASE),
                            END_Y=40'(bitnet_board_pkg::SCRATCH_BASE+bitnet_board_pkg::SCRATCH_BYTES);
    integer ticks=0,pending=0,issued=0,commands=0;
    logic [31:0] expected_token;
    logic [39:0] expected_y;
    logic [6:0] inject=0;
    logic held=0;
    logic [95:0] held_descriptor;
    assign copy_cmd_ready=resetn && pending==0 && ticks%5==0;
    always @(posedge clk) begin
        ticks++;
        if(ticks>5000000) $fatal(1,"Embedding timeout");
        if(!resetn) begin pending<=0; copy_done<=0; copy_result_errors<=0; held<=0; end
        else begin
            if(held && (!copy_cmd_valid || {copy_src_addr,copy_dst_addr,copy_length}!==held_descriptor))
                $fatal(1,"Embedding descriptor changed while stalled");
            held<=copy_cmd_valid && !copy_cmd_ready;
            held_descriptor<={copy_src_addr,copy_dst_addr,copy_length};
            if(copy_ack) begin
                if(pending) $fatal(1,"Early copy ACK");
                copy_done<=0; copy_result_errors<=0;
            end
            if(pending) begin
                pending<=pending-1;
                if(pending==1) begin copy_done<=1; copy_result_errors<=inject; end
            end
            if(copy_cmd_valid && copy_cmd_ready) begin
                // Independent pinned checkpoint geometry, not DUT constants.
                if(copy_src_addr!==40'h800001000+expected_token*40'd5120 ||
                   copy_dst_addr!==expected_y || copy_length!=2560 || copy_done || pending || issued)
                    $fatal(1,"Bad embedding descriptor token=%0d",expected_token);
                issued++; pending<=3;
            end
        end
    end
    task automatic run(input logic [31:0] token,input logic [39:0] y,
                       input logic [1:0] expected_error,input logic [6:0] fault=0);
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"Not ready");
        expected_token=token; expected_y=y; issued=0; inject=fault;
        cmd_token=token; cmd_y_addr=y; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0; cmd_token='1; cmd_y_addr='1;
        // Pulses while busy must neither ACK the result nor enqueue work.
        while(!done) begin
            ack=1; cmd_valid=busy; @(negedge clk); #1;
            ack=0; cmd_valid=0;
        end
        if(busy || !cmd_ready || errors!==expected_error || copy_errors!==fault ||
           issued!=(expected_error==1 ? 0 : 1) || copy_done || pending)
            $fatal(1,"Embedding result mismatch token=%0d e=%h",token,errors);
        repeat(2) @(negedge clk);
        if(!done || errors!==expected_error) $fatal(1,"Lost completion");
        commands++;
        if(commands%2==0) begin
            ack=1; @(negedge clk); #1; ack=0;
            if(done || errors || copy_errors) $fatal(1,"ACK failed");
        end
    endtask
    initial begin
        repeat(4) @(negedge clk); #1; resetn=1;
        for(integer token=0;token<128256;token++) run(token,Y,0);
        run(128255,END_Y-5120,0);
        run(128256,Y,1); run(32'hffffffff,Y,1);
        run(0,Y-16,1); run(0,Y+1,1); run(0,END_Y-5104,1);
        run(0,40'h800001000,1); run(0,40'hfffffffff0,1);
        for(integer bit_index=0;bit_index<7;bit_index++) begin
            run(7,Y,2,7'b1<<bit_index); run(8,Y,0);
        end
        // Global reset cancels an active command only with the peer reset too.
        @(negedge clk); #1;
        expected_token=9; expected_y=Y; issued=0; inject=0;
        cmd_token=9; cmd_y_addr=Y; cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
        wait(pending!=0); @(negedge clk); #1; resetn=0;
        repeat(3) @(negedge clk); #1; resetn=1;
        @(negedge clk); #1;
        if(done || busy || errors || copy_errors || copy_done || pending)
            $fatal(1,"Reset retained active embedding state");
        run(10,Y,0);
        $display("PASS: %0d embedding commands",commands); $finish;
    end
endmodule
