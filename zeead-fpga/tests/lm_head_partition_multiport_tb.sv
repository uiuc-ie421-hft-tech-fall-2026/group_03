`timescale 1ns / 1ps
module lm_head_partition_multiport_tb #(parameter integer PORTS=3);
    import bitnet_board_pkg::*;
    logic clk=0; always #5 clk=~clk;
    logic resetn=0,cmd_valid=0,cmd_ready,cmd_capture=0,ack=0,busy,done;
    logic [39:0] cmd_hidden_addr,cmd_logits_addr,child_hidden_addr,child_logits_addr[PORTS];
    logic [31:0] cmd_first_row,cmd_rows,selected_token,completed_rows,cycles,read_beats,write_beats;
    logic [15:0] selected_logit;
    logic [3:0] errors,child_errors[PORTS];
    logic [2:0] engine_errors,child_engine_errors[PORTS];
    logic [PORTS-1:0] child_cmd_valid,child_cmd_ready,child_done;
    logic [31:0] child_first_row[PORTS],child_rows[PORTS],child_token[PORTS],
                 child_completed_rows[PORTS],child_read_beats[PORTS],child_write_beats[PORTS];
    logic child_capture;
    logic [15:0] child_logit[PORTS];
    integer remaining[PORTS],accepts[PORTS],start_accepts[PORTS];
    integer expected_offset[PORTS],expected_rows[PORTS];
    integer expected_first,expected_total,expected_active,expected_winner,commands=0;
    logic [39:0] expected_hidden,expected_logits;
    logic expected_capture;
    logic [15:0] values[PORTS];
    logic [3:0] inject_errors[PORTS];
    logic [3:0] expected_errors;
    logic [2:0] expected_engine_errors;
    lm_head_partition_controller #(.PORTS(PORTS)) dut(.*);
    assign child_cmd_ready='1;

    always @(posedge clk) begin
        for(integer i=0;i<PORTS;i++) begin
            if(!resetn) begin
                remaining[i]<=0; accepts[i]<=0; child_done[i]<=0;
                child_errors[i]<=0; child_engine_errors[i]<=0;
                child_token[i]<=0; child_logit[i]<=0; child_completed_rows[i]<=0;
                child_read_beats[i]<=0; child_write_beats[i]<=0;
            end else if(child_cmd_valid[i]) begin
                if(expected_rows[i]==0 || child_hidden_addr!==expected_hidden ||
                   child_logits_addr[i]!==expected_logits+40'(expected_offset[i]*2) ||
                   child_first_row[i]!==32'(expected_first+expected_offset[i]) ||
                   child_rows[i]!==32'(expected_rows[i]) || child_capture!==expected_capture)
                    $fatal(1,"PORTS=%0d child %0d partition mismatch",PORTS,i);
                remaining[i]<=3+i; accepts[i]<=accepts[i]+1; child_done[i]<=0;
                child_token[i]<=child_first_row[i]; child_logit[i]<=values[i];
                child_completed_rows[i]<=child_rows[i];
                child_read_beats[i]<=100+child_rows[i];
                child_write_beats[i]<=child_capture ? (child_rows[i]+7)/8 : 0;
            end else if(remaining[i]!=0) begin
                remaining[i]<=remaining[i]-1;
                if(remaining[i]==1) begin
                    child_done[i]<=1;child_errors[i]<=inject_errors[i];
                    child_engine_errors[i]<=inject_errors[i][3] ? 3'(1<<(i%3)) : 0;
                end
            end
        end
    end

    task automatic launch;
        @(negedge clk); #1;
        if(!cmd_ready) $fatal(1,"PORTS=%0d parent not ready",PORTS);
        cmd_valid=1;
        @(negedge clk); #1; cmd_valid=0;
    endtask
    task automatic finish;
        wait(done); @(negedge clk); #1;
        if(busy) $fatal(1,"PORTS=%0d parent still busy",PORTS);
        ack=1; @(negedge clk); #1; ack=0;
        if(done) $fatal(1,"PORTS=%0d ACK failed",PORTS);
        commands++;
    endtask
    // Reference ordering for the argmax, written independently of the RTL's
    // greater(): bf16 sign-magnitude mapped to a signed integer key, with +0
    // and -0 both mapping to 0 so they compare equal.
    function automatic integer logit_key(input logic [15:0] v);
        logit_key = v[14:0]==0 ? 0 : v[15] ? -integer'(v[14:0]) : integer'(v[14:0]);
    endfunction
    // right_wins: 0 all equal, 1 last lane wins, 2 alternating +0/-0,
    // 3 -0 then +0, 4 caller has already filled values[].
    task automatic run_case(input integer rows,first,cap,inplace,right_wins);
        integer cursor,base_eights,quotient,remainder,quota,chunk,best_key,winner_lane;
        cmd_rows=32'(rows); cmd_first_row=32'(first); cmd_capture=cap!=0;
        cmd_hidden_addr=40'(SCRATCH_BASE+4096);
        cmd_logits_addr=inplace ? cmd_hidden_addr : 40'(SCRATCH_BASE+16384);
        expected_hidden=cmd_hidden_addr; expected_logits=cmd_logits_addr;
        expected_capture=cmd_capture; expected_first=first; expected_total=rows;
        base_eights=rows>>3; quotient=base_eights/PORTS; remainder=base_eights%PORTS;
        chunk=((rows/2)+7)&~7;
        cursor=0; expected_active=0; expected_winner=first; winner_lane=-1; best_key=0;
        expected_errors=0;expected_engine_errors=0;
        for(integer i=0;i<PORTS;i++) begin
            start_accepts[i]=accepts[i];
            if(PORTS==2 && rows>8 && !inplace) begin
                // The accepted two-port split: ceil(rows/2) rounded up to 8.
                expected_offset[i]=i*chunk;
                expected_rows[i]=i*chunk>=rows ? 0 :
                    (i==PORTS-1 || rows-i*chunk<chunk) ? rows-i*chunk : chunk;
            end else begin
                expected_offset[i]=cursor;
                quota=(quotient+(i<remainder))*8;
                if(rows<=8 || inplace) expected_rows[i]=i==0 ? rows : 0;
                else expected_rows[i]=i==PORTS-1 ? rows-cursor : quota;
                cursor+=expected_rows[i];
            end
            if(right_wins!=4)
                values[i]=right_wins==1 && i==PORTS-1 ? 16'h4000 :
                          right_wins==2 ? (i%2 ? 16'h8000 : 16'h0000) :
                          right_wins==3 && i==0 ? 16'h8000 :
                          right_wins==3 ? 16'h0000 : 16'h3f80;
            if(expected_rows[i]!=0) begin
                expected_active++;
                // Lanes hold ascending row ranges, so scanning lanes in index
                // order and replacing only on strictly greater gives the
                // earliest global row among the maxima.
                if(winner_lane<0 || logit_key(values[i])>best_key) begin
                    winner_lane=i; best_key=logit_key(values[i]);
                    expected_winner=first+expected_offset[i];
                end
                expected_errors|=inject_errors[i];
                if(inject_errors[i][3]) expected_engine_errors|=3'(1<<(i%3));
            end
        end
        launch();
        cmd_rows=0; cmd_first_row=32'hffffffff; cmd_hidden_addr=0;
        cmd_logits_addr=0; cmd_capture=!cmd_capture;
        finish();
        if(errors!==expected_errors || engine_errors!==expected_engine_errors ||
           completed_rows!==32'(rows) ||
           read_beats!==32'(rows+100*expected_active) ||
           write_beats!==32'(cap ? (rows+7)/8 : 0) ||
           selected_token!==(expected_errors ? 32'hffffffff : 32'(expected_winner)) ||
           selected_logit!==(expected_errors ? 16'h0000 : values[winner_lane]))
            $fatal(1,"PORTS=%0d aggregate mismatch rows=%0d mode=%0d: token %0d/%0d logit %h/%h errors %h/%h",
                   PORTS,rows,right_wins,selected_token,expected_errors ? -1 : expected_winner,
                   selected_logit,expected_errors ? 16'h0000 : values[winner_lane],errors,expected_errors);
        for(integer i=0;i<PORTS;i++)
            if(accepts[i]!=start_accepts[i]+(expected_rows[i]!=0))
                $fatal(1,"PORTS=%0d child %0d launch count",PORTS,i);
    endtask

    task automatic reset_during_setup(input integer after_prepare);
        cmd_rows=33; cmd_first_row=100; cmd_capture=0;
        cmd_hidden_addr=40'(SCRATCH_BASE+4096);
        cmd_logits_addr=40'(SCRATCH_BASE+16384);
        launch();
        if(after_prepare) @(negedge clk);
        #1; resetn=0;
        repeat(3) @(negedge clk); #1;
        if(busy || done || child_cmd_valid) $fatal(1,"PORTS=%0d setup reset failed",PORTS);
        resetn=1;
    endtask

    initial begin
        repeat(3) @(negedge clk); #1; resetn=1;
        for(integer i=0;i<PORTS;i++) inject_errors[i]=0;
        for(integer n=1;n<=33;n++) run_case(n,100,1,0,0);
        run_case(19,100,1,1,0); // Capture overlap uses one child.
        run_case(33,100,0,0,1); // Last partition wins numeric argmax.
        run_case(33,100,0,0,2); // +0/-0 ties across pair boundary.
        run_case(33,100,0,0,3); // -0/+0 ties retain the first token and bits.
        // 4'(1<<i) is zero from lane 4 up, so cycle the four error bits.
        for(integer i=0;i<PORTS;i++) begin
            inject_errors[i]=4'(1<<(i%4));run_case(33,100,1,0,0);inject_errors[i]=0;
        end
        // Same faults with every lane active (16 rows per lane plus a 3-row
        // tail), so lanes 4 and up are launched and their faults must surface.
        for(integer i=0;i<PORTS;i++) begin
            inject_errors[i]=4'(1<<(i%4));run_case(16*PORTS+3,100,1,0,0);inject_errors[i]=0;
        end
        // Winner in every lane position. The losers rise with lane index so
        // a later lane always looks attractive without being the maximum.
        for(integer w=0;w<PORTS;w++) begin
            for(integer i=0;i<PORTS;i++) values[i]=i==w ? 16'h4000 : 16'(16'h3f00+i);
            run_case(16*PORTS+3,100,0,0,4);
        end
        // Exact ties across every adjacent lane boundary: the lower lane must
        // win, keeping its own bit pattern for +0/-0.
        for(integer b=0;b<PORTS-1;b++) begin
            for(integer i=0;i<PORTS;i++) values[i]=i==b || i==b+1 ? 16'h4000 : 16'h3f80;
            run_case(16*PORTS+3,100,0,0,4);
            for(integer i=0;i<PORTS;i++) values[i]=i==b ? 16'h8000 : i==b+1 ? 16'h0000 : 16'hbf80;
            run_case(16*PORTS+3,100,0,0,4);
            for(integer i=0;i<PORTS;i++) values[i]=i==b ? 16'h0000 : i==b+1 ? 16'h8000 : 16'hbf80;
            run_case(16*PORTS+3,100,0,0,4);
        end
        // Every split remainder 0..PORTS-1. At PORTS>8 this includes
        // remainders >= 8, which a three-bit split_remainder truncates.
        for(integer r=0;r<PORTS;r++) run_case(8*(PORTS+r)+5,100,0,0,1);
        // Gaps in the enabled set: lanes 0..k-1 take whole groups of eight,
        // the last lane takes a 3-row tail, lanes k..PORTS-2 stay disabled.
        // A disabled lane's logit register is +0, so with every active value
        // negative it would win if the reduction did not skip it.
        if(PORTS>=3) begin
            for(integer k=1;k<=PORTS-2;k++) begin
                for(integer i=0;i<PORTS;i++) values[i]=i==PORTS-1 ? 16'hbf80 : 16'hc000;
                run_case(8*k+3,100,0,0,4);
                // Tie across the gap: the lane before it beats the last lane.
                for(integer i=0;i<PORTS;i++) values[i]=i==k-1 || i==PORTS-1 ? 16'h4000 : 16'h3f80;
                run_case(8*k+3,100,0,0,4);
            end
        end
        run_case(6,128250,1,0,0); // Final vocabulary row.
        run_case(128256,0,0,0,0); // Largest valid row count.
        reset_during_setup(0); run_case(33,100,0,0,0);
        reset_during_setup(1); run_case(33,100,0,0,0);
        for(integer bad=0;bad<6;bad++) begin
            cmd_rows=32; cmd_first_row=0; cmd_capture=0;
            cmd_hidden_addr=40'(SCRATCH_BASE+4096); cmd_logits_addr=40'(SCRATCH_BASE+16384);
            case(bad)
                0: cmd_rows=0;
                1: cmd_rows=32'hffffffff;
                2: cmd_rows=32'h10000000;
                3: cmd_first_row=32'hffffffff;
                4: cmd_first_row=32'h10000000;
                5: cmd_first_row=128250;
            endcase
            for(integer i=0;i<PORTS;i++) start_accepts[i]=accepts[i];
            launch();
            cmd_rows=32; cmd_first_row=100; cmd_hidden_addr=40'(SCRATCH_BASE+4096);
            cmd_logits_addr=40'(SCRATCH_BASE+16384); cmd_capture=0;
            finish();
            if(cycles!==2) $fatal(1,"PORTS=%0d invalid descriptor validation cadence",PORTS);
            if(errors!==1 || selected_token!==32'hffffffff || child_cmd_valid)
                $fatal(1,"PORTS=%0d invalid descriptor accepted",PORTS);
            for(integer i=0;i<PORTS;i++)
                if(accepts[i]!=start_accepts[i]) $fatal(1,"PORTS=%0d invalid child launch",PORTS);
        end
        $display("PASS: PORTS=%0d %0d partition controller commands",PORTS,commands);
        $finish;
    end
    initial begin #1000000; $fatal(1,"PORTS=%0d watchdog",PORTS); end
endmodule
