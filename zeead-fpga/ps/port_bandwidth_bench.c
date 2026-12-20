// Concurrent HP0 checksum reader and HP1 ternary matrix traffic, no RTL changes.
// Polling deliberately avoids interrupt delivery skew in this diagnostic.
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include "board_config.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { COLS=6912, ROWS=4096, BYTES=COLS*ROWS/4,
       ACT=4096, OUT=16384, WEIGHTS=65536, SEPARATE=WEIGHTS+BYTES+4096,
       GUARD=0x13579bdf };
static volatile uint32_t *scratch;
static void address(unsigned reg, uint64_t value) {
    wr(reg,(uint32_t)value); wr(reg+4,(uint32_t)(value>>32));
}
static uint32_t weight(unsigned i) {
    // Each row is all +1 or -1; independent integer result is +/- COLS.
    return (i/(COLS/16))%2 ? 0 : 0xaaaaaaaa;
}
static void check_inputs(void) {
    barrier();
    for (unsigned i=0;i<COLS/4;i++)
        require(scratch[ACT/4+i]==0x01010101,"Activation changed");
    for (unsigned i=0;i<BYTES/4;i++) {
        require(scratch[WEIGHTS/4+i]==weight(i),"Weight input changed");
        require(scratch[SEPARATE/4+i]==(0x12345678u+i),"HP0 input changed");
    }
    const unsigned offsets[]={ACT,OUT,WEIGHTS,SEPARATE};
    const unsigned lengths[]={COLS,ROWS*4,BYTES,BYTES};
    for (unsigned j=0;j<4;j++) for (unsigned i=0;i<4;i++)
        require(scratch[offsets[j]/4-4+i]==GUARD &&
                scratch[(offsets[j]+lengths[j])/4+i]==GUARD,"Scratch canary damaged");
}
int main(int argc,char **argv) {
    if (argc!=2) { fprintf(stderr,"Usage: %s results.json\n",argv[0]); return 1; }
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&12)==12,"DDR/matrix ABI unavailable");
    require(!(rd(0x104)&1) && !(rd(0x204)&1) && !(rd(0x304)&1) &&
            !(rd(0x404)&1) && !(rd(0x604)&1),"Existing hardware command active");
    require(SEPARATE+BYTES+16<BITNET_SCRATCH_BYTES,"Scratch fixture exceeds reservation");
    FILE *f=fopen(argv[1],"w"); if (!f) fail("Open bandwidth results");
    scratch=map_reserved_scratch();
    for (unsigned i=0;i<COLS/4;i++) scratch[ACT/4+i]=0x01010101;
    uint32_t checksums[2]={0,0};
    for (unsigned i=0;i<BYTES/4;i++) {
        uint32_t a=weight(i), b=0x12345678u+i;
        scratch[WEIGHTS/4+i]=a; scratch[SEPARATE/4+i]=b;
        checksums[0]^=a; checksums[1]^=b;
    }
    const unsigned offsets[]={ACT,OUT,WEIGHTS,SEPARATE};
    const unsigned lengths[]={COLS,ROWS*4,BYTES,BYTES};
    for (unsigned j=0;j<4;j++) for (unsigned i=0;i<4;i++) {
        scratch[offsets[j]/4-4+i]=GUARD;
        scratch[(offsets[j]+lengths[j])/4+i]=GUARD;
    }
    check_inputs();
    unsigned irq_enable=rd(0x14), record=0;
    wr(0x14,0);
    address(0x208,BITNET_SCRATCH_BASE+ACT);
    address(0x210,BITNET_SCRATCH_BASE+WEIGHTS);
    address(0x218,BITNET_SCRATCH_BASE+OUT);
    wr(0x220,COLS|(ROWS<<16)); wr(0x23c,0); wr(0x240,0);
    wr(0x110,BYTES);
    fprintf(f,"{\"clock_hz\":%u,\"capabilities\":%u,\"rows\":%u,\"cols\":%u,"
            "\"stream_bytes\":%u,\"records\":[\n",rd(12),rd(8),ROWS,COLS,BYTES);
    // Alternate standalone/combined trials to expose drift; both launch orders.
    for (unsigned trial=0;trial<6;trial++) for (unsigned layout=0;layout<2;layout++)
    for (unsigned mode=0;mode<3;mode++) {
        int hp0=mode!=1, hp1=mode!=0;
        address(0x108,BITNET_SCRATCH_BASE+(layout ? SEPARATE : WEIGHTS));
        for (unsigned i=0;i<ROWS;i++) scratch[OUT/4+i]=GUARD;
        barrier(); wr(0x130,1); wr(0x238,1);
        double start=now();
        if (trial%2) { if(hp1) wr(0x200,1); if(hp0) wr(0x100,3); }
        else { if(hp0) wr(0x100,3); if(hp1) wr(0x200,1); }
        int overlap=mode==2 && (rd(0x104)&1) && (rd(0x204)&1);
        while ((hp0 && !(rd(0x104)&2)) || (hp1 && !(rd(0x204)&2)))
            require(now()-start<2.0,"Bandwidth timeout: inspect engines before reusing hardware");
        double elapsed=now()-start;
        require(mode!=2 || overlap,"Concurrent engines did not overlap");
        if (hp0) require(rd(0x104)==2 && rd(0x11c)==BYTES/16 &&
                         rd(0x134)==checksums[layout],"HP0 status/beat/checksum failure");
        if (hp1) {
            require(rd(0x204)==2 && rd(0x228)==(BYTES+COLS)/16 &&
                    rd(0x22c)==ROWS/4,"HP1 status/beat failure");
            for (unsigned i=0;i<ROWS;i++) require(scratch[OUT/4+i]==
                (uint32_t)(i%2 ? -COLS : COLS),"HP1 integer result mismatch");
        } else for (unsigned i=0;i<ROWS;i++)
            require(scratch[OUT/4+i]==GUARD,"Inactive HP1 wrote output");
        fprintf(f,"%s{\"trial\":%u,\"layout\":\"%s\",\"mode\":\"%s\","
                "\"hp1_first\":%s,\"overlap_observed\":%s,\"host_seconds\":%.9f,"
                "\"hp0_cycles\":%u,\"hp0_beats\":%u,\"hp0_address_stalls\":%u,"
                "\"hp0_data_stalls\":%u,\"hp0_memory_wait\":%u,"
                "\"hp1_cycles\":%u,\"hp1_read_beats\":%u,\"hp1_write_beats\":%u,"
                "\"hp1_read_wait\":%u,\"hp1_compute_stalls\":%u}",
                record++ ? ",\n" : "",trial,layout ? "separate" : "shared",
                mode==0 ? "hp0" : mode==1 ? "hp1" : "both",trial%2 ? "true" : "false",
                overlap ? "true" : "false",elapsed,
                hp0 ? rd(0x118):0,hp0 ? rd(0x11c):0,hp0 ? rd(0x120):0,
                hp0 ? rd(0x124):0,hp0 ? rd(0x128):0,
                hp1 ? rd(0x224):0,hp1 ? rd(0x228):0,hp1 ? rd(0x22c):0,
                hp1 ? rd(0x230):0,hp1 ? rd(0x234):0);
        fflush(f);
        wr(0x130,1); wr(0x238,1);
    }
    check_inputs();
    fprintf(f,"\n],\"input_readback_and_canaries_pass\":true}\n");
    require(!ferror(f) && fclose(f)==0,"Write bandwidth results");
    wr(0x14,irq_enable);
    unmap_reserved_scratch(scratch); close_control();
    printf("PASS: %u bandwidth trials; exact matrix outputs, checksums, inputs and canaries\n",record);
    return 0;
}
