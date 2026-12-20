    // Independent literal oracle: do not import DUT tensor/workspace constants.
    task automatic expected_descriptor;
        base=40'h800000000+656674816+expected_layer*13987840;
        etype=0; eop=0; elen=2560; erows=2560; ea=0; eb=0; ez=0; es=0;
        case(peer_stage)
            0: begin eop=4; ea=ex; eb=base; ez=ew; end
            1: begin etype=1; ea=ew; eb=base+45056; es=base+40960; ez=ew+'h2000; end
            2: begin etype=1; ea=ew; eb=base+1359872; es=base+1355776; ez=ew+'h4000; erows=640; end
            3: begin etype=1; ea=ew; eb=base+1691648; es=base+1687552; ez=ew+'h4800; erows=640; end
            4: begin eop=5; ea=ew+'h2000; ez=ea; end
            5: begin eop=5; ea=ew+'h4000; ez=ea; elen=640; end
            6: begin etype=2; end
            7: begin eop=4; ea=ew+'h6000; eb=base+16384; ez=ew+'h8000; end
            8: begin etype=1; ea=ew+'h8000; eb=base+2023424; es=base+2019328; ez=ew+'ha000; end
            9: begin eop=1; ea=ex; eb=ew+'ha000; ez=ew+'hc000; end
            10: begin eop=4; ea=ew+'hc000; eb=base+8192; ez=ew+'he000; end
            11: begin etype=1; ea=ew+'he000; eb=base+3338240; es=base+3334144; ez=ew+'h10000; erows=6912; end
            12: begin etype=1; ea=ew+'he000; eb=base+6881280; es=base+6877184; ez=ew+'h14000; erows=6912; end
            13: begin eop=3; ea=ew+'h10000; ez=ew+'h18000; elen=6912; end
            14: begin eop=2; ea=ew+'h18000; eb=ew+'h14000; ez=ew+'h1c000; elen=6912; end
            15: begin eop=4; ea=ew+'h1c000; eb=base+24576; ez=ew+'h20000; elen=6912; end
            16: begin etype=1; ea=ew+'h20000; eb=base+10424320; es=base+10420224; ez=ew+'h24000; elen=6912; end
            17: begin eop=1; ea=ew+'hc000; eb=ew+'h24000; ez=ey; end
            default: $fatal(1,"Unexpected stage %0d",peer_stage);
        endcase
    endtask
    function automatic logic [39:0] row(input integer l,kv,h,p);
        row=CACHE+(((l*2+kv)*5+h)*4096+p)*256;
    endfunction
