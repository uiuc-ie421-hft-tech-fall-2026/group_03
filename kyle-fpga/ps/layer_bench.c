// Transport resident-layer fixtures and compare bits; all inference is in PL.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { CMD=0x500, STATUS=0x504, X_LO=0x508, Y_LO=0x510, WORK_LO=0x518,
       LAYER=0x520, POSITION=0x524, CYCLES=0x528, STAGES=0x52c,
       ENGINE_ERRORS=0x530, ATTN_ERRORS=0x534, ACK=0x538,
       X=0x40000, Y=0x42000, WORK_BYTES=0x26000, CACHE_BYTES=10485760 };
static const unsigned lengths[18]={2560,2560,640,640,2560,640,2560,2560,2560,
                                  2560,2560,6912,6912,6912,6912,6912,2560,2560};
static const unsigned offsets[18]={0,0x2000,0x4000,0x4800,0x2000,0x4000,0x6000,0x8000,0xa000,
                                  0xc000,0xe000,0x10000,0x14000,0x18000,0x1c000,0x20000,0x24000,0xffffffff};
static const unsigned checked_stages[16]={0,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17};
static volatile uint32_t *scratch,*cache;
static uint32_t cached_expected[2][5][5][64],next_slot[2][5][64];
static unsigned records,compared;
static FILE *results;
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void address(unsigned reg,uint64_t value) { wr(reg,(uint32_t)value); wr(reg+4,(uint32_t)(value>>32)); }
static void idle(void) {
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) && !(rd(0x204)&1) && !(rd(0x304)&1) && !(rd(0x404)&1),
            "DMA still active; wait or reload firmware");
}
static void command(unsigned clear,unsigned expected_error,unsigned expected_stages) {
    wr(ACK,1); enable_irq(); wr(CMD,clear ? 3 : 1); (void)wait_irq();
    unsigned status=rd(STATUS);
    if (status!=(2|(expected_error<<3))) {
        fprintf(stderr,"Layer status=%08x stages=%08x engine=%08x attention=%08x\n",
                status,rd(STAGES),rd(ENGINE_ERRORS),rd(ATTN_ERRORS));
        fail("Layer command failed");
    }
    require(((rd(STAGES)>>8)&31)==expected_stages && (rd(0x18)&124)==64,
            "Layer completion/IRQ mismatch");
    require(!rd(ENGINE_ERRORS) && !rd(ATTN_ERRORS),"Layer engine reported an error");
    idle();
}
static unsigned cache_index(unsigned kind,unsigned head,unsigned position,unsigned word) {
    return ((kind*5+head)*4096+position)*64+word;
}
static unsigned reject_descriptors(void) {
    uint64_t base=BITNET_SCRATCH_BASE;
    const struct { unsigned layer,position,error; uint64_t x,y,w; } cases[]={
        {30,0,1,base+X,base+Y,base}, {0,4096,1,base+X,base+Y,base},
        {0,1,2,base+X,base+Y,base}, {0,0,1,base+X+1,base+Y,base},
        {0,0,1,base+X,base+Y+1,base}, {0,0,1,base+X,base+Y,base+1},
        {0,0,1,base,base+Y,base}, {0,0,1,base+X,base,base},
        {0,0,1,base+X,base+X+16,base}, {0,0,1,base-16,base+Y,base},
        {0,0,1,base+X,base+BITNET_SCRATCH_BYTES-16,base},
        {0,0,1,base+X,base+Y,base+BITNET_SCRATCH_BYTES-WORK_BYTES+16}
    };
    const unsigned counters[]={0x11c,0x228,0x32c,0x434};
    for (unsigned i=0;i<sizeof cases/sizeof cases[0];i++) {
        uint32_t before[4]; for (unsigned n=0;n<4;n++) before[n]=rd(counters[n]);
        wr(LAYER,cases[i].layer); wr(POSITION,cases[i].position);
        address(X_LO,cases[i].x); address(Y_LO,cases[i].y); address(WORK_LO,cases[i].w);
        command(0,cases[i].error,0);
        for (unsigned n=0;n<4;n++) require(rd(counters[n])==before[n],"Rejected layer issued DMA");
        wr(ACK,1);
    }
    return sizeof cases/sizeof cases[0];
}
static void fixture(const char *path) {
    idle(); FILE *file=fopen(path,"rb"); if (!file) fail("open layer fixture");
    unsigned char header[32],buffer[13824];
    require(fread(header,1,32,file)==32 && !memcmp(header,"BNTLAY1\0",8),"Invalid layer fixture header");
    unsigned layer=le32(header+8),position=le32(header+12),in_place=le32(header+16);
    require(layer==0 && position==records && position<5 && in_place<=1 && le32(header+20)==16 &&
            !le32(header+24) && !le32(header+28),"Unexpected layer fixture sequence");
    unsigned y=in_place ? X : Y;
    for (unsigned i=0;i<WORK_BYTES/4;i++) scratch[i]=0xa55a1234;
    for (unsigned i=0;i<1280;i++) scratch[(Y/4)+i]=0xdeadbeef;
    require(fread(buffer,1,5120,file)==5120,"Truncated layer input");
    for (unsigned i=0;i<1280;i++) scratch[X/4+i]=le32(buffer+4*i);
    for (unsigned i=1;i<=4;i++) {
        scratch[X/4-i]=scratch[(X+5120)/4+i-1]=0xa55a1234;
        scratch[Y/4-i]=scratch[(Y+5120)/4+i-1]=0xa55a1234;
    }
    for (unsigned kind=0;kind<2;kind++) for (unsigned head=0;head<5;head++) for (unsigned w=0;w<64;w++)
        next_slot[kind][head][w]=cache[cache_index(kind,head,position+1,w)];
    barrier();
    address(X_LO,BITNET_SCRATCH_BASE+X); address(Y_LO,BITNET_SCRATCH_BASE+y);
    address(WORK_LO,BITNET_SCRATCH_BASE); wr(LAYER,layer); wr(POSITION,position);
    double start=now(); command(0,0,18); double elapsed=now()-start;
    unsigned cycles=rd(CYCLES);
    require((rd(STAGES)&31)==17,"Missing final residual completion");
    barrier();
    for (unsigned entry=0;entry<16;entry++) {
        unsigned char descriptor[12];
        require(fread(descriptor,1,12,file)==12,"Truncated layer comparison descriptor");
        unsigned stage=le32(descriptor),offset=le32(descriptor+4),length=le32(descriptor+8);
        require(stage==checked_stages[entry] && offset==offsets[stage] && length==lengths[stage],
                "Layer comparison descriptor mismatch");
        require(fread(buffer,1,length*2,file)==length*2,"Truncated layer comparison data");
        unsigned result_offset=stage==17 ? y : offset;
        for (unsigned w=0;w<length/2;w++) {
            uint32_t actual=scratch[result_offset/4+w],expected=le32(buffer+w*4);
            if (actual!=expected) {
                fprintf(stderr,"Layer token=%u stage=%u word=%u got=%08x expected=%08x\n",
                        position,stage,w,actual,expected); fail("Layer intermediate mismatch");
            }
            if (stage==3 || stage==5) cached_expected[stage==3][position][w/64][w%64]=expected;
        }
        compared+=length;
        if (stage!=17) for (unsigned w=0;w<4;w++)
            require(scratch[(offset+length*2)/4+w]==0xa55a1234,"Layer workspace canary damaged");
    }
    require(fgetc(file)==EOF && !ferror(file),"Trailing layer fixture bytes"); fclose(file);
    for (unsigned kind=0;kind<2;kind++) for (unsigned head=0;head<5;head++) for (unsigned w=0;w<64;w++) {
        for (unsigned p=0;p<=position;p++)
            require(cache[cache_index(kind,head,p,w)]==cached_expected[kind][p][head][w],"Layer cache prefix differs");
        require(cache[cache_index(kind,head,position+1,w)]==next_slot[kind][head][w],"Unprocessed cache slot changed");
    }
    for (unsigned i=1;i<=4;i++) require(scratch[X/4-i]==0xa55a1234 && scratch[(X+5120)/4+i-1]==0xa55a1234 &&
            scratch[Y/4-i]==0xa55a1234 && scratch[(Y+5120)/4+i-1]==0xa55a1234,"Layer output canary damaged");
    fprintf(results,"%s{\"layer\":0,\"position\":%u,\"in_place\":%s,\"cycles\":%u,\"host_seconds\":%.9f,"
            "\"compared_stages\":16,\"compared_elements\":58880}",records ? ",\n" : "",position,
            in_place ? "true" : "false",cycles,elapsed);
    records++; wr(ACK,1); require(!(rd(0x18)&64),"Layer IRQ did not clear");
    printf("PASS: layer 0 position %u, 16 intermediates, cycles=%u\n",position,cycles);
}
int main(int argc,char **argv) {
    if (argc!=8) { fprintf(stderr,"Usage: %s results.json model.bin token0.bin ... token4.bin\n",argv[0]); return EXIT_FAILURE; }
    FILE *model=fopen(argv[2],"rb"); if (!model) fail("open resident model image");
    check_model_file(model); open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&1024) && rd(0x53c)==WORK_BYTES,"Layer firmware missing");
    idle();
    volatile uint32_t *resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
    double before=compare_model(model,resident,0);
    scratch=map_reserved_scratch(); cache=map_reserved_region(BITNET_MODEL_KV_OFFSET,CACHE_BYTES,0);
    results=fopen(argv[1],"w"); if (!results) fail("open layer results");
    fprintf(results,"{\"clock_hz\":%u,\"capabilities\":%u,\"records\":[\n",rd(12),rd(8));
    wr(0x14,64); command(1,0,0); wr(ACK,1); unsigned rejected=reject_descriptors();
    for (int i=3;i<argc;i++) fixture(argv[i]);
    command(1,0,0); wr(ACK,1); wr(0x14,0);
    double after=compare_model(model,resident,0);
    fprintf(results,"\n],\"rejected_descriptors\":%u,\"compared_elements\":%u,"
            "\"model_verified_bytes\":%llu,\"model_before_seconds\":%.6f,\"model_after_seconds\":%.6f,\"passed\":true}\n",
            rejected,compared,(unsigned long long)BITNET_MODEL_BYTES,before,after);
    if (fclose(results) || fclose(model)) fail("close layer files");
    unmap_reserved_region(resident,BITNET_MODEL_BYTES); unmap_reserved_region(cache,CACHE_BYTES);
    unmap_reserved_scratch(scratch); close_control();
    printf("PASS: %u layer tokens, %u BF16 comparisons, %u invalid descriptors\n",records,compared,rejected);
    return EXIT_SUCCESS;
}
