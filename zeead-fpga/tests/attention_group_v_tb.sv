`timescale 1ns / 1ps
module attention_group_v_tb #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4);
    logic cmd_single=0;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    always #5 clk=~clk;
    logic [12:0] cmd_tokens=0;
    logic [2:0] errors;
    logic [15:0] p_data=0;
    logic [127:0] v_data=0;
    logic p_valid=0,p_last=0,v_valid=0,v_last=0,p_ready,v_ready;
    logic [127:0] out_data;
    logic [1:0] out_head;
    logic out_valid,out_last,out_ready=0;
    attention_group_v #(.HEADS(HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS)) dut(.*);
    logic [15:0] probabilities[16384];
    logic [127:0] values[65536],expected[64];
    integer fd,cases,n,pos,flags,want_errors,parsed,qi,ki,oi,cycles;
    logic qf,kf,of,stalled;
    logic [130:0] held;
    logic [31:0] rng=32'h752ab;
    task automatic tick; @(posedge clk);#1;endtask
    initial begin
        repeat(3) tick();resetn=1;tick();
        for(integer invalid=0;invalid<2;invalid++) begin
            cmd_tokens=invalid==0 ? 0 : 4097;
            cmd_valid=1;tick();cmd_valid=0;
            if(!done || errors!=1 || busy || out_valid || p_ready || v_ready) $fatal(1,"bad descriptor");
            ack=1;tick();ack=0;
        end
        // Reset while children are waiting for queries, then reuse normally.
        cmd_tokens=2;cmd_valid=1;tick();cmd_valid=0;repeat(4)tick();
        resetn=0;tick();resetn=1;tick();
        if(busy || done || !cmd_ready) $fatal(1,"reset");
        fd=$fopen("vectors.txt","r");parsed=$fscanf(fd,"%d",cases);
        if(parsed!=1) $fatal(1,"fixture header");
        for(integer c=0;c<cases;c++) begin
            parsed=$fscanf(fd,"%d %d %d %d",n,pos,flags,want_errors);
            if(parsed!=4) $fatal(1,"descriptor fixture");
            for(integer i=0;i<HEADS*n;i++) parsed=$fscanf(fd,"%h",probabilities[i]);
            for(integer i=0;i<n*16;i++) parsed=$fscanf(fd,"%h",values[i]);
            for(integer i=0;i<HEADS*16;i++) parsed=$fscanf(fd,"%h",expected[i]);
            cmd_tokens=n;cmd_valid=1;tick();cmd_valid=0;
            cmd_tokens=0;
            qi=0;ki=0;oi=0;cycles=0;stalled=0;
            while(!done) begin
                @(negedge clk);
                rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                // Commands and ACKs during ownership cannot alter the work.
                cmd_valid=cycles==10;ack=cycles==20;
                if(!p_valid || qf) p_valid=qi<HEADS*n && rng[3:0]<12;
                p_data=qi<HEADS*n ? probabilities[qi] : 0;
                p_last=qi==HEADS*n-1 || (flags==1 && qi==3);
                if(!v_valid || kf) v_valid=ki<n*16 && rng[7:4]<12;
                v_data=ki<n*16 ? values[ki] : 0;
                v_last=(ki==n*16-1) && flags!=2;
                out_ready=rng[11:8]<11;
                @(posedge clk);
                if(stalled && (!out_valid || held!=={out_head,out_last,out_data})) $fatal(1,"unstable stalled score");
                stalled=out_valid&&!out_ready;held={out_head,out_last,out_data};
                qf=p_valid&&p_ready;kf=v_valid&&v_ready;of=out_valid&&out_ready;
                if(of) begin
                    if(oi>=16*HEADS || out_head!=oi/16 || out_last!=(oi%16==15) || out_data!==expected[oi])
                        $fatal(1,"case %0d score %0d got %h expected %h head %0d",c,oi,out_data,expected[oi],out_head);
                    oi++;
                end
                if(qf)qi++;if(kf)ki++;cycles++;
                #1;
                if(cycles>2000000) $fatal(1,"watchdog");
            end
            p_valid=0;v_valid=0;cmd_valid=0;ack=0;
            if(errors!=want_errors || qi!=HEADS*n || ki!=n*16 || oi!=HEADS*16 || busy)
                $fatal(1,"case %0d errors/counts q=%0d k=%0d out=%0d errors=%0d expected=%0d",c,qi,ki,oi,errors,want_errors);
            $display("PROFILE case=%0d heads=%0d tokens=%0d cycles=%0d probabilities=%0d v_beats=%0d output_beats=%0d",c,HEADS,n,cycles,qi,ki,oi);
            repeat(3)tick();if(!done) $fatal(1,"completion hold");ack=1;tick();ack=0;
        end
        $display("PASS: %0d grouped V commands at %0d heads",cases,HEADS);$finish;
    end
endmodule
