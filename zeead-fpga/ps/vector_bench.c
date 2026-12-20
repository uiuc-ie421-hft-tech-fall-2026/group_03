// Verify BF16 normalization, activation, gating and residual vectors through
// DDR -> PL -> DDR against results computed independently from the checkpoint.
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <ctype.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { IRQ_ENABLE=0x14, IRQ_STATUS=0x18, CMD=0x300, STATUS=0x304,
       A_LO=0x308, A_HI=0x30c, B_LO=0x310, B_HI=0x314, Y_LO=0x318, Y_HI=0x31c,
       LENGTH=0x320, EPSILON=0x324, CYCLES=0x328, READ_BEATS=0x32c,
       WRITE_BEATS=0x330, READ_WAIT=0x334, ACK=0x338, INVERSE=0x33c, POSITION=0x340 };
static volatile uint32_t *scratch;
static volatile uint32_t *resident;
static FILE *results;
static unsigned records;

static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static void copy_payload(FILE *source,volatile uint32_t *destination,uint32_t bytes) {
    unsigned char buffer[16384];
    while (bytes) {
        uint32_t count=bytes<sizeof buffer ? bytes : sizeof buffer;
        require(fread(buffer,1,count,source)==count,"Truncated fixture payload");
        for (uint32_t i=0;i<count;i+=4) *destination++=le32(buffer+i);
        bytes-=count;
    }
    barrier();
}
static void address(unsigned reg,uint64_t addr) {
    wr(reg,(uint32_t)addr); wr(reg+4,(uint32_t)(addr>>32));
}
static unsigned reject_descriptors(void) {
    const uint64_t base=BITNET_SCRATCH_BASE;
    const struct { unsigned op,length,position; uint64_t a,b,y; } cases[]={
        {0,0,0,base,base+128,base+256},
        {0,7,0,base,base+128,base+256},
        {0,6920,0,base,base+16384,base+32768},
        {6,8,0,base,base+128,base+256},
        {0,8,0,base+1,base+128,base+256},
        {0,8,0,base,base+128,base+257},
        {1,8,0,base,base+129,base+256},
        {0,8,0,BITNET_DDR_BASE-16,base+128,base+256},
        {0,16,0,BITNET_DDR_LIMIT-16,base+128,base+256},
        {0,16,0,base,base+128,BITNET_DDR_LIMIT-16},
        {1,16,0,base,BITNET_DDR_LIMIT-16,base+256},
        {1,16,0,base,base+128,base+144},
        {5,128,4096,base,0,base+16384},
        {5,128,65535,base,0,base+16384},
        {5,120,0,base,0,base+16384},
        {5,3328,0,base,0,base+16384},
        {5,256,0,base,0,base+16},
        {5,256,0,base+16,0,base},
    };
    unsigned rejected=0;
    for (unsigned i=0;i<sizeof cases/sizeof cases[0];i++) {
        if (cases[i].op==5) {
            if (!(rd(8)&256)) continue;
            wr(POSITION,cases[i].position);
        }
        address(A_LO,cases[i].a); address(B_LO,cases[i].b); address(Y_LO,cases[i].y);
        wr(LENGTH,cases[i].length); wr(ACK,1); enable_irq();
        wr(CMD,1|(cases[i].op<<1)); (void)wait_irq();
        require(rd(STATUS)==6 && rd(READ_BEATS)==0 && rd(WRITE_BEATS)==0 &&
                (rd(IRQ_STATUS)&16),"Invalid vector descriptor was not rejected before DMA");
        wr(ACK,1); require(!(rd(IRQ_STATUS)&16),"Rejected vector IRQ did not clear");
        rejected++;
    }
    printf("PASS: %u invalid vector descriptors rejected without DMA\n",rejected);
    return rejected;
}
static void fixture(const char *path,uint64_t weight_offset) {
    const char *name=strrchr(path,'/'); name=name ? name+1 : path;
    for (const char *p=name;*p;p++)
        require(isalnum((unsigned char)*p)||*p=='_'||*p=='.'||*p=='-',"Invalid fixture filename");
    FILE *f=fopen(path,"rb");
    if (!f) fail("open vector fixture");
    unsigned char header[32];
    require(fread(header,1,sizeof header,f)==sizeof header && !memcmp(header,"BNTVEC1\0",8),
            "Wrong fixture header");
    uint32_t operation=le32(header+8),length=le32(header+12),epsilon=le32(header+16);
    uint32_t flags=le32(header+20),expected_errors=le32(header+24);
    uint32_t position=le32(header+28);
    uint32_t in_place=flags&1,from_model=(flags>>1)&1;
    uint32_t binary=operation==1||operation==2||operation==4;
    require(operation<=5 && length && length<=6912 && !(length%8) && flags<=3 &&
            !(expected_errors&~8u) && (!from_model || binary) && (!resident || from_model),
            "Invalid fixture descriptor");
    require(rd(8)&128,"Firmware lacks the vector engine");
    if (operation==5) {
        require((rd(8)&256) && position<4096 && length<=3200 && !(length%128),
                "RoPE firmware missing or invalid position/head count");
        wr(POSITION,position);
    } else require(position==0,"Non-RoPE fixture has a position");
    uint32_t bytes=length*2;
    // Deliberately cross page boundaries; a separate destination sits outside
    // both operand spans unless the fixture asks for an in-place result.
    uint32_t aoffset=4096-16;
    uint32_t boffset=(aoffset+bytes+4095)/4096*4096+4096-16;
    uint32_t yoffset=(boffset+bytes+4095)/4096*4096+4096-16;
    require((uint64_t)yoffset+bytes+16<=BITNET_SCRATCH_BYTES,"Fixture exceeds scratch allocation");
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) && !(rd(0x204)&1) &&
            (!(rd(8)&512) || !(rd(0x404)&1)),
            "Another engine still active; reload firmware before testing");
    copy_payload(f,scratch+aoffset/4,bytes);
    uint64_t second_address=BITNET_SCRATCH_BASE+boffset;
    if (binary && from_model && resident) {
        require(!(weight_offset%16) && weight_offset<BITNET_MODEL_BYTES &&
                bytes<=BITNET_MODEL_BYTES-weight_offset,"Resident tensor bounds/alignment invalid");
        // Compare the fixture's copy against the resident tensor, then read the
        // operand straight out of the model image rather than from scratch.
        unsigned char buffer[16384];
        for (uint32_t offset=0;offset<bytes;) {
            uint32_t count=bytes-offset<sizeof buffer ? bytes-offset : sizeof buffer;
            require(fread(buffer,1,count,f)==count,"Truncated resident weight reference");
            for (uint32_t i=0;i<count;i+=4)
                require(resident[(weight_offset+offset+i)/4]==le32(buffer+i),
                        "Resident weights differ from fixture");
            offset+=count;
        }
        second_address=BITNET_DDR_BASE+weight_offset;
    } else if (binary) copy_payload(f,scratch+boffset/4,bytes);
    uint16_t *expected=malloc(length*sizeof *expected);
    if (!expected) fail("allocate reference results");
    for (uint32_t i=0;i<length;i++) {
        unsigned char word[2];
        require(fread(word,1,2,f)==2,"Missing reference element");
        expected[i]=(uint16_t)(word[0]|word[1]<<8);
    }
    require(fgetc(f)==EOF && !ferror(f),"Trailing fixture data/read error");
    fclose(f);
    uint32_t destination=in_place ? aoffset : yoffset;
    volatile uint32_t *output=scratch+destination/4;
    for (int i=1;i<=4;i++) { output[-i]=0xa55a1234; output[bytes/4+i-1]=0xa55a1234; }
    barrier();
    address(A_LO,BITNET_SCRATCH_BASE+aoffset); address(B_LO,second_address);
    address(Y_LO,BITNET_SCRATCH_BASE+destination);
    wr(LENGTH,length); wr(EPSILON,epsilon);
    wr(ACK,1); enable_irq();
    double start=now(); wr(CMD,1|(operation<<1)); (void)wait_irq(); double elapsed=now()-start;
    uint32_t status=rd(STATUS),cycles=rd(CYCLES),rbeats=rd(READ_BEATS),wbeats=rd(WRITE_BEATS);
    /* Fixtures carry core errors; DMA inserts descriptor error at bit zero,
       then MMIO places the DMA errors above busy/done. */
    if (status!=(2|(expected_errors<<3))) {
        fprintf(stderr,"%s: status=%08x expected=%08x\n",name,status,2|(expected_errors<<3));
        fail("Vector command error");
    }
    uint32_t irq_status=rd(IRQ_STATUS);
    /* RoPE processes element pairs; all engines emit eight elements per
       output beat, so element count is not a valid minimum cycle count. */
    if (!(irq_status&16) || rbeats!=(binary ? 2 : 1)*length/8 || wbeats!=length/8 ||
        cycles<length/8) {
        fprintf(stderr,"%s: IRQ=%08x cycles=%u length=%u read_beats=%u write_beats=%u\n",
                name,irq_status,cycles,length,rbeats,wbeats);
        fail("Vector IRQ/counters wrong");
    }
    barrier();
    for (uint32_t i=0;i<length;i++) {
        uint32_t got=(output[i/2]>>((i%2)*16))&0xffff;
        if (got!=expected[i]) {
            fprintf(stderr,"%s element %u: got %04x expected %04x\n",name,i,got,expected[i]);
            fail("Vector element differs from independent checkpoint reference");
        }
    }
    for (int i=1;i<=4;i++)
        require(output[-i]==0xa55a1234 && output[bytes/4+i-1]==0xa55a1234,
                "Vector output canary damaged");
    free(expected);
    double rate=(double)length*rd(12)/cycles/1e6;
    printf("PASS: %s op %u length %u, %u cycles, %.3f Melem/s\n",name,operation,length,cycles,rate);
    fprintf(results,"%s{\"fixture\":\"%s\",\"op\":%u,\"length\":%u,\"cycles\":%u,\"read_beats\":%u,"
            "\"write_beats\":%u,\"read_wait\":%u,\"inverse\":%u,\"Melem_s\":%.6f,\"errors\":%u,"
            "\"host_seconds\":%.9f,\"in_place\":%s,\"second_operand\":\"%s\",\"position\":%u}",
            records++ ? ",\n" : "",name,operation,length,cycles,rbeats,wbeats,rd(READ_WAIT),
            rd(INVERSE),rate,expected_errors,elapsed,in_place ? "true" : "false",
            from_model && resident ? "model" : binary ? "scratch" : "none",position);
    wr(ACK,1); require(!(rd(IRQ_STATUS)&16),"Vector IRQ did not clear");
}
int main(int argc,char **argv) {
    if (argc<3) {
        fprintf(stderr,"Usage: %s results.json [--resident model.bin offsets.txt] fixture.bin...\n",argv[0]);
        return EXIT_FAILURE;
    }
    int first_fixture=2;
    FILE *offsets=NULL;
    double model_verify_seconds=0;
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&128),"Vector firmware missing");
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) && !(rd(0x204)&1) &&
            (!(rd(8)&512) || !(rd(0x404)&1)),
            "Abandoned command; reload before testing");
    if (!strcmp(argv[2],"--resident")) {
        require(argc>=6,"Missing resident image/offsets/fixtures");
        first_fixture=5;
        FILE *model=fopen(argv[3],"rb");
        if (!model) fail("open resident model reference");
        check_model_file(model);
        resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
        model_verify_seconds=compare_model(model,resident,0);
        fclose(model);
        offsets=fopen(argv[4],"r");
        if (!offsets) fail("open resident tensor offsets");
    }
    scratch=map_reserved_scratch();
    results=fopen(argv[1],"w");
    if (!results) fail("open vector results");
    fprintf(results,"{\"clock_hz\":%u,\"resident_model\":%s,\"model_verify_seconds\":%.9f,\"records\":[\n",
            rd(12),resident ? "true" : "false",model_verify_seconds);
    wr(IRQ_ENABLE,16);
    unsigned rejected=reject_descriptors();
    for (int i=first_fixture;i<argc;i++) {
        uint64_t weight_offset=0;
        if (offsets) require(fscanf(offsets,"%" SCNu64,&weight_offset)==1,"Missing resident tensor offset");
        fixture(argv[i],weight_offset);
    }
    if (offsets) {
        char extra[2];
        require(fscanf(offsets,"%1s",extra)==EOF && !ferror(offsets),"Extra resident tensor offsets");
        fclose(offsets);
    }
    wr(IRQ_ENABLE,0);
    fprintf(results,"\n],\"rejected_descriptors\":%u,\"passed\":true}\n",rejected);
    if (fclose(results)) fail("write vector results");
    unmap_reserved_scratch(scratch);
    if (resident) unmap_reserved_region(resident,BITNET_MODEL_BYTES);
    close_control();
    printf("PASS: %u DDR vector fixtures\n",records);
    return EXIT_SUCCESS;
}
