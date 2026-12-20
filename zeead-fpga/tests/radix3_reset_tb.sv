`timescale 1ns / 1ps
module radix3_reset_tb;
    logic clk=0,resetn=0,in_valid=0,in_last=0,out_ready=1;
    always #5 clk=~clk;
    logic [127:0] in_data=0;
    wire b_ready,c_ready,b_valid,c_valid,b_last,c_last,b_error,c_error;
    wire [159:0] b_codes,c_codes;
    radix3_decode_baseline baseline(.clk(clk),.resetn(resetn),.in_data(in_data),.in_valid(in_valid),
        .in_last(in_last),.in_ready(b_ready),.out_codes(b_codes),.out_valid(b_valid),
        .out_last(b_last),.out_error(b_error),.out_ready(out_ready));
    radix3_decode candidate(.clk(clk),.resetn(resetn),.in_data(in_data),.in_valid(in_valid),
        .in_last(in_last),.in_ready(c_ready),.out_codes(c_codes),.out_valid(c_valid),
        .out_last(c_last),.out_error(c_error),.out_ready(out_ready));
    logic model_valid=0,model_last=0,model_error=0;
    logic [159:0] model_codes=0;
    logic [31:0] rng=32'h6172515;
    logic coverage[0:15][0:255];
    integer accepted=0,retired=0,flushed=0,cycles=0,reset_clocks=0,payload_differences=0;
    always @(posedge clk) begin
        cycles++;
        if(cycles>10000) $fatal(1,"Bounded decoder timeout");
        if(!resetn) begin
            if(model_valid) flushed++;
            model_valid=0;model_last=0;reset_clocks++;
        end else begin
            if(model_valid && out_ready) retired++;
            if(!model_valid || out_ready) begin
                model_valid=in_valid;model_last=in_last;
                if(in_valid) begin
                    accepted++;model_error=0;
                    for(integer lane=0;lane<16;lane++) begin
                        integer value;
                        value=in_data[lane*8+:8];coverage[lane][value]=1;
                        if(value>242) begin model_error=1;value=121;end
                        for(integer digit=0;digit<5;digit++) begin
                            model_codes[(lane*5+digit)*2+:2]=2'(value%3);value=value/3;
                        end
                    end
                end
            end
        end
        // Check after synchronous valid updates and synchronous ROM reads.
        #1;
        if(c_ready!==b_ready || c_valid!==b_valid || c_valid!==model_valid ||
           c_ready!==(resetn && (!model_valid || out_ready))) $fatal(1,"Decoder handshake mismatch");
        if(!resetn && (b_valid || c_valid || b_ready || c_ready || b_last || c_last))
            $fatal(1,"Decoder reset state not clear after active edge");
        if(c_valid && ({c_codes,c_error,c_last}!=={b_codes,b_error,b_last} ||
                       {c_codes,c_error,c_last}!=={model_codes,model_error,model_last}))
            $fatal(1,"Valid-qualified decoder mismatch cycle%0d",cycles);
        if(!resetn && !c_valid && ({c_codes,c_error}!=={b_codes,b_error})) payload_differences++;
    end
    task automatic drive(input integer value,input logic valid,last,ready,rst);
        @(negedge clk);#1;
        for(integer lane=0;lane<16;lane++) in_data[lane*8+:8]=8'(value+lane*17);
        in_valid=valid;in_last=last;out_ready=ready;resetn=rst;
    endtask
    initial begin
        for(integer lane=0;lane<16;lane++)
            for(integer value=0;value<256;value++) coverage[lane][value]=0;
        drive(0,0,0,1,0);drive(1,0,0,1,0);
        // Continuous one-beat-per-clock traffic covers all bytes in every slot.
        for(integer value=0;value<256;value++) drive(value,1,value%13==0,1,1);
        drive(0,0,0,1,1);drive(0,0,0,1,1);
        if(accepted!=256 || retired!=256) $fatal(1,"Continuous latency/II lost a beat");
        for(integer lane=0;lane<16;lane++)
            for(integer value=0;value<256;value++)
                if(!coverage[lane][value]) $fatal(1,"Missing byte%0d position%0d",value,lane);
        // Deterministic stalls and reset while in_valid remains high. Invalid
        // ROM payload may change under reset; valid-qualified outputs may not.
        for(integer index=0;index<1024;index++) begin
            rng=rng ^ (rng<<13);rng=rng ^ (rng>>17);rng=rng ^ (rng<<5);
            drive(int'(rng[7:0]),rng[8],rng[9],rng[11:10]!=0,index%97!=0);
        end
        drive(0,0,0,1,1);drive(0,0,0,1,1);
        // Block a valid output, assert reset, hold input valid and alternate
        // payloads during reset, then deassert directly into back-to-back beats.
        drive(17,1,1,0,1);drive(18,0,0,0,1);
        drive(255,1,1,0,0);drive(0,1,0,0,0);drive(121,1,1,1,0);
        drive(31,1,0,0,1);drive(32,1,1,0,1);drive(33,1,0,1,1);
        drive(34,1,1,1,1);drive(35,1,0,1,1);
        drive(0,0,0,1,1);drive(0,0,0,1,1);
        // Also reset an empty stage with in_valid high and out_ready high.
        drive(255,1,0,1,0);drive(79,1,1,1,1);drive(80,1,0,1,1);
        drive(0,0,0,1,1);drive(0,0,0,1,1);
        @(negedge clk);#1;
        if(model_valid || accepted!=retired+flushed || payload_differences==0)
            $fatal(1,"Decoder drain/reset accounting or invalid-payload coverage failed");
        $display("PASS: radix reset exact valid outputs, 256 bytes x16 positions, accepted%0d retired%0d reset-flushed%0d reset-clocks%0d invalid-payload-differences%0d, latency1 II1",accepted,retired,flushed,reset_clocks,payload_differences);
        $finish;
    end
endmodule
