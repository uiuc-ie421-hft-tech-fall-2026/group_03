// Board-only fixture transport and comparison; all attention arithmetic is PL.
#define _POSIX_C_SOURCE 200809L
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { IRQ_ENABLE=0x14, IRQ_STATUS=0x18, CMD=0x400, STATUS=0x404,
       Q_LO=0x408, K_LO=0x410, V_LO=0x418, Y_LO=0x420, TOKENS=0x428,
       POSITION=0x42c, CYCLES=0x430, READ_BEATS=0x434, WRITE_BEATS=0x438,
       READ_WAIT=0x43c, ACK=0x440 };
static volatile uint32_t *scratch;
static FILE *results;
static unsigned records;
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void idle(void) {
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) && !(rd(0x204)&1) && !(rd(0x304)&1),
            "Abandoned DDR command; reload firmware before testing");
}
static void address(unsigned reg,uint64_t value) {
    wr(reg,(uint32_t)value); wr(reg+4,(uint32_t)(value>>32));
}
static void copy_payload(FILE *f,unsigned offset,unsigned bytes) {
    unsigned char buffer[16384];
    while (bytes) {
        unsigned count=bytes<sizeof buffer ? bytes : sizeof buffer;
        require(fread(buffer,1,count,f)==count,"Truncated attention payload");
        for (unsigned i=0;i<count;i+=4) scratch[(offset+i)/4]=le32(buffer+i);
        offset+=count; bytes-=count;
    }
}
static void fixture(const char *path) {
    idle();
    const char *name=strrchr(path,'/'); name=name ? name+1 : path;
    for (const char *p=name;*p;p++)
        require(isalnum((unsigned char)*p)||*p=='_'||*p=='.'||*p=='-',"Invalid fixture name");
    FILE *f=fopen(path,"rb"); if (!f) fail("open attention fixture");
    unsigned char header[32],expected[256];
    require(fread(header,1,32,f)==32 && !memcmp(header,"BNTATT1\0",8),"Wrong attention header");
    unsigned tokens=le32(header+8),position=le32(header+12),in_place=le32(header+16);
    unsigned errors=le32(header+20);
    require(tokens && tokens<=4096 && position<tokens && in_place<=1 && !(errors&~4u) &&
            !le32(header+24) && !le32(header+28),"Invalid attention fixture descriptor");
    // Each read stream crosses a 4 KiB boundary; K/V each have room for 4096 heads.
    unsigned q=0xff0,k=0x10fff0,v=0x30fff0,y=in_place ? q : 0x500ff0;
    require(y+272<=BITNET_SCRATCH_BYTES && v+tokens*256+16<=BITNET_SCRATCH_BYTES,
            "Attention fixture exceeds scratch");
    copy_payload(f,q,256); copy_payload(f,k,tokens*256); copy_payload(f,v,tokens*256);
    require(fread(expected,1,256,f)==256 && fgetc(f)==EOF && !ferror(f),"Invalid attention reference size");
    fclose(f);
    volatile uint32_t *output=scratch+y/4;
    for (int i=1;i<=4;i++) { output[-i]=0xa55a1234; output[63+i]=0xa55a1234; }
    if (!in_place) for (unsigned i=0;i<64;i++) output[i]=0xdeadbeef;
    barrier();
    address(Q_LO,BITNET_SCRATCH_BASE+q); address(K_LO,BITNET_SCRATCH_BASE+k);
    address(V_LO,BITNET_SCRATCH_BASE+v); address(Y_LO,BITNET_SCRATCH_BASE+y);
    wr(TOKENS,tokens); wr(POSITION,position); wr(ACK,1); enable_irq();
    double start=now(); wr(CMD,1); (void)wait_irq(); double elapsed=now()-start;
    unsigned status=rd(STATUS),cycles=rd(CYCLES),reads=rd(READ_BEATS),writes=rd(WRITE_BEATS);
    if (status!=(2|(errors<<3))) {
        fprintf(stderr,"%s status=%08x expected=%08x\n",name,status,2|(errors<<3));
        fail("Attention status mismatch");
    }
    require((rd(IRQ_STATUS)&32) && reads==16+32*tokens && writes==16 && cycles>=reads,
            "Attention IRQ/counters mismatch");
    barrier();
    for (unsigned i=0;i<64;i++) {
        uint32_t got=output[i],want=le32(expected+4*i);
        if (got!=want) {
            fprintf(stderr,"%s word %u got=%08x expected=%08x\n",name,i,got,want);
            fail("Attention output differs from reference");
        }
    }
    for (int i=1;i<=4;i++) require(output[-i]==0xa55a1234 && output[63+i]==0xa55a1234,
                                 "Attention canary damaged");
    fprintf(results,"%s{\"fixture\":\"%s\",\"tokens\":%u,\"position\":%u,\"in_place\":%s,"
            "\"cycles\":%u,\"read_beats\":%u,\"write_beats\":%u,\"read_wait\":%u,"
            "\"errors\":%u,\"host_seconds\":%.9f}",records++ ? ",\n" : "",name,tokens,position,
            in_place ? "true" : "false",cycles,reads,writes,rd(READ_WAIT),errors,elapsed);
    wr(ACK,1); require(!(rd(IRQ_STATUS)&32),"Attention IRQ did not clear");
    printf("PASS: %s tokens=%u position=%u cycles=%u\n",name,tokens,position,cycles);
}
static unsigned reject_descriptors(void) {
    uint64_t base=BITNET_SCRATCH_BASE;
    const struct { unsigned tokens,position; uint64_t q,k,v,y; } cases[]={
        {0,0,base,base+512,base+1024,base+2048},
        {4097,0,base,base+512,base+1024,base+2048},
        {1,1,base,base+512,base+1024,base+2048},
        {1,0,base+1,base+512,base+1024,base+2048},
        {1,0,base,base+513,base+1024,base+2048},
        {1,0,base,base+512,base+1025,base+2048},
        {1,0,base,base+512,base+1024,base+2049},
        {1,0,BITNET_DDR_BASE-16,base+512,base+1024,base+2048},
        {1,0,base,BITNET_DDR_LIMIT-16,base+1024,base+2048},
        {1,0,base,base+512,BITNET_DDR_LIMIT-16,base+2048},
        {1,0,base,base+512,base+1024,BITNET_DDR_LIMIT-16},
        {1,0,base,base+512,base+1024,base+16},
        {1,0,base,base+512,base+1024,base+512},
        {1,0,base,base+512,base+1024,base+1024},
    };
    unsigned count=sizeof cases/sizeof cases[0];
    for (unsigned i=0;i<count;i++) {
        address(Q_LO,cases[i].q); address(K_LO,cases[i].k);
        address(V_LO,cases[i].v); address(Y_LO,cases[i].y);
        wr(TOKENS,cases[i].tokens); wr(POSITION,cases[i].position);
        wr(ACK,1); enable_irq(); wr(CMD,1); (void)wait_irq();
        require(rd(STATUS)==6 && rd(READ_BEATS)==0 && rd(WRITE_BEATS)==0 &&
                (rd(IRQ_STATUS)&32),"Invalid attention descriptor was not rejected before DMA");
        wr(ACK,1); require(!(rd(IRQ_STATUS)&32),"Rejected attention IRQ did not clear");
    }
    return count;
}
int main(int argc,char **argv) {
    if (argc<3) { fprintf(stderr,"Usage: %s results.json fixture.bin...\n",argv[0]); return EXIT_FAILURE; }
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&512),"Attention firmware missing");
    idle(); scratch=map_reserved_scratch();
    results=fopen(argv[1],"w"); if (!results) fail("open attention results");
    fprintf(results,"{\"clock_hz\":%u,\"capabilities\":%u,\"records\":[\n",rd(12),rd(8));
    wr(IRQ_ENABLE,32); unsigned rejected=reject_descriptors();
    for (int i=2;i<argc;i++) fixture(argv[i]);
    wr(IRQ_ENABLE,0);
    fprintf(results,"\n],\"rejected_descriptors\":%u,\"passed\":true}\n",rejected);
    if (fclose(results)) fail("write attention results");
    unmap_reserved_scratch(scratch); close_control();
    printf("PASS: %u attention fixtures, %u rejected descriptors\n",records,rejected);
    return EXIT_SUCCESS;
}
