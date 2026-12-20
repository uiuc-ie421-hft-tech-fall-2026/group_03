`timescale 1ns / 1ps
module attention_group_head_tb #(parameter integer HEADS=2, WEIGHTED_DIMENSIONS=4);
    integer active_heads=HEADS;
    logic cmd_single=0;
    logic clk=0,resetn=0,cmd_valid=0,cmd_ready,ack=0,busy,done;
    always #5 clk=~clk;
    logic [12:0] cmd_tokens=0,cmd_position=0;
    logic [2:0] errors;
    logic [127:0] q_data=0,k_data=0,v_data=0;
    logic q_valid=0,q_last=0,k_valid=0,k_last=0,q_ready,k_ready;
    logic [127:0] out_data;
    logic v_valid=0,v_last=0,v_ready;
    logic [1:0] out_head;
    logic out_valid,out_last,out_ready=0;
    attention_group_head #(.HEADS(HEADS),.WEIGHTED_DIMENSIONS(WEIGHTED_DIMENSIONS)) dut(.*);
    logic [127:0] queries[64],keys[65536],values[65536];
    logic [127:0] expected[64];
    logic [15:0] probabilities[16384];
    integer fd,cases,n,pos,flags,want_errors,parsed,qi,ki,vi,pi,oi,cycles;
    logic qf,kf,vf,of,stalled;
    logic [130:0] held;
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
            cmd_single=(flags&8)!=0;active_heads=cmd_single ? 1 : HEADS;flags=flags&7;
            for(integer i=0;i<active_heads*16;i++) parsed=$fscanf(fd,"%h",queries[i]);
            for(integer i=0;i<n*16;i++) parsed=$fscanf(fd,"%h",keys[i]);
            for(integer i=0;i<n*16;i++) parsed=$fscanf(fd,"%h",values[i]);
            for(integer i=0;i<n*active_heads;i++) parsed=$fscanf(fd,"%h",probabilities[i]);
            for(integer i=0;i<active_heads*16;i++) parsed=$fscanf(fd,"%h",expected[i]);
            cmd_tokens=n;cmd_position=pos;cmd_valid=1;tick();cmd_valid=0;
            cmd_tokens=0;cmd_position=8191;cmd_single=!cmd_single;
            qi=0;ki=0;vi=0;pi=0;oi=0;cycles=0;stalled=0;
            while(!done) begin
                @(negedge clk);
                rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
                // Commands and ACKs during ownership cannot alter the work.
                cmd_valid=cycles==10;ack=cycles==20;
                if(!q_valid || qf) q_valid=qi<active_heads*16 && rng[3:0]<12;
                q_data=qi<active_heads*16 ? queries[qi] : 0;
                q_last=qi==active_heads*16-1 || (flags==1 && qi==3);
                if(!k_valid || kf) k_valid=ki<n*16 && rng[7:4]<12;
                k_data=ki<n*16 ? keys[ki] : 0;
                k_last=(ki==n*16-1) && flags!=2;
                if(!v_valid || vf) v_valid=vi<n*16 && rng[15:12]<12;
                v_data=vi<n*16 ? values[vi] : 0;
                v_last=(vi==n*16-1) && flags!=3;
                out_ready=rng[11:8]<11;
                @(posedge clk);
                if(stalled && (!out_valid || held!=={out_head,out_last,out_data})) $fatal(1,"unstable stalled score");
                stalled=out_valid&&!out_ready;held={out_head,out_last,out_data};
                qf=q_valid&&q_ready;kf=k_valid&&k_ready;vf=v_valid&&v_ready;of=out_valid&&out_ready;
                if(dut.v_p_valid && dut.v_p_ready) begin
                    if(pi>=n*active_heads || dut.v_probability!==probabilities[pi] || dut.v_p_last!=(pi==n*active_heads-1))
                        $fatal(1,"case %0d probability %0d got %h expected %h",c,pi,dut.v_probability,probabilities[pi]);
                    pi++;
                end
                if(of) begin
                    if(oi>=16*active_heads || out_head!=oi/16 || out_last!=(oi%16==15) || out_data!==expected[oi])
                        $fatal(1,"case %0d score %0d got %h expected %h head %0d",c,oi,out_data,expected[oi],out_head);
                    oi++;
                end
                if(qf)qi++;if(kf)ki++;if(vf)vi++;cycles++;
                #1;
                if(cycles>8000000) $fatal(1,"watchdog");
            end
            q_valid=0;k_valid=0;v_valid=0;cmd_valid=0;ack=0;
            if(errors!=want_errors || qi!=active_heads*16 || ki!=n*16 || oi!=active_heads*16 || vi!=n*16 || pi!=n*active_heads || busy)
                $fatal(1,"case %0d errors/counts q=%0d k=%0d out=%0d errors=%0d expected=%0d",c,qi,ki,oi,errors,want_errors);
            $display("PROFILE case=%0d heads=%0d tokens=%0d cycles=%0d q_beats=%0d k_beats=%0d v_beats=%0d probabilities=%0d output_beats=%0d",c,HEADS,n,cycles,qi,ki,vi,pi,oi);
            repeat(3)tick();if(!done) $fatal(1,"completion hold");ack=1;tick();ack=0;
        end
        $display("PASS: %0d grouped attention commands at %0d heads",cases,HEADS);$finish;
    end
endmodule
