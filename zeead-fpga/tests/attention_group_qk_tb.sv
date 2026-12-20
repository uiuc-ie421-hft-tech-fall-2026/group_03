`timescale 1ns / 1ps
module attention_group_qk_tb #(parameter integer HEADS=2);
    logic cmd_single=0;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    always #5 clk=~clk;
    logic [12:0] cmd_tokens=0,cmd_position=0;
    logic [2:0] errors;
    logic [127:0] q_data=0,k_data=0;
    logic q_valid=0,q_last=0,k_valid=0,k_last=0,q_ready,k_ready;
    logic [15:0] out_score;
    logic [1:0] out_head;
    logic out_valid,out_last,out_ready=0;
    attention_group_qk #(.HEADS(HEADS)) dut(.*);
    logic [127:0] queries[64],keys[65536];
    logic [15:0] expected[16384];
    integer fd,cases,n,pos,flags,want_errors,parsed,qi,ki,oi,cycles;
    logic qf,kf,of,stalled;
    logic [18:0] held;
    logic [31:0] rng=32'h752ab;
    task automatic tick; @(posedge clk);#1;endtask
    initial begin
        repeat(3) tick();resetn=1;tick();
        for(integer invalid=0;invalid<3;invalid++) begin
            cmd_tokens=invalid==0 ? 0 : invalid==1 ? 4097 : 4;cmd_position=invalid==2 ? 4 : 0;
            cmd_valid=1;tick();cmd_valid=0;
            if(!done || errors!=1 || busy || out_valid || q_ready || k_ready) $fatal(1,"bad descriptor");
            ack=1;tick();ack=0;
        end
        // Reset while children are waiting for queries, then reuse normally.
        cmd_tokens=2;cmd_position=1;cmd_valid=1;tick();cmd_valid=0;repeat(4)tick();
        resetn=0;tick();resetn=1;tick();
        if(busy || done || !cmd_ready) $fatal(1,"reset");
        fd=$fopen("vectors.txt","r");parsed=$fscanf(fd,"%d",cases);
        if(parsed!=1) $fatal(1,"fixture header");
        for(integer c=0;c<cases;c++) begin
            parsed=$fscanf(fd,"%d %d %d %d",n,pos,flags,want_errors);
            if(parsed!=4) $fatal(1,"descriptor fixture");
            for(integer i=0;i<HEADS*16;i++) parsed=$fscanf(fd,"%h",queries[i]);
            for(integer i=0;i<n*16;i++) parsed=$fscanf(fd,"%h",keys[i]);
            for(integer i=0;i<n*HEADS;i++) parsed=$fscanf(fd,"%h",expected[i]);
            cmd_tokens=n;cmd_position=pos;cmd_valid=1;tick();cmd_valid=0;
            cmd_tokens=0;cmd_position=8191;
            qi=0;ki=0;oi=0;cycles=0;stalled=0;
            while(!done) begin
                @(negedge clk);
                rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                // Commands and ACKs during ownership cannot alter the work.
                cmd_valid=cycles==10;ack=cycles==20;
                if(!q_valid || qf) q_valid=qi<HEADS*16 && rng[3:0]<12;
                q_data=qi<HEADS*16 ? queries[qi] : 0;
                q_last=qi==HEADS*16-1 || (flags==1 && qi==3);
                if(!k_valid || kf) k_valid=ki<n*16 && rng[7:4]<12;
                k_data=ki<n*16 ? keys[ki] : 0;
                k_last=(ki==n*16-1) && flags!=2;
                out_ready=rng[11:8]<11;
                @(posedge clk);
                if(stalled && (!out_valid || held!=={out_head,out_last,out_score})) $fatal(1,"unstable stalled score");
                stalled=out_valid&&!out_ready;held={out_head,out_last,out_score};
                qf=q_valid&&q_ready;kf=k_valid&&k_ready;of=out_valid&&out_ready;
                if(of) begin
                    if(oi>=n*HEADS || out_head!=oi%HEADS || out_last!=(oi/HEADS==n-1) || out_score!==expected[oi])
                        $fatal(1,"case %0d score %0d got %h expected %h head %0d",c,oi,out_score,expected[oi],out_head);
                    oi++;
                end
                if(qf)qi++;if(kf)ki++;cycles++;
                #1;
                if(cycles>2000000) $fatal(1,"watchdog");
            end
            q_valid=0;k_valid=0;cmd_valid=0;ack=0;
            if(errors!=want_errors || qi!=HEADS*16 || ki!=n*16 || oi!=n*HEADS || busy)
                $fatal(1,"case %0d errors/counts q=%0d k=%0d out=%0d errors=%0d expected=%0d",c,qi,ki,oi,errors,want_errors);
            $display("PROFILE case=%0d heads=%0d tokens=%0d cycles=%0d q_beats=%0d k_beats=%0d scores=%0d",c,HEADS,n,cycles,qi,ki,oi);
            repeat(3)tick();if(!done) $fatal(1,"completion hold");ack=1;tick();ack=0;
        end
        $display("PASS: %0d grouped QK commands at %0d heads",cases,HEADS);$finish;
    end
endmodule
