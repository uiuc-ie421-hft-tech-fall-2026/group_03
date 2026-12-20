// Verify complete packed checkpoint projections through DDR -> PL -> DDR.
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

enum { IRQ_ENABLE=0x14, IRQ_STATUS=0x18, CMD=0x200, STATUS=0x204,
       ACT_LO=0x208, ACT_HI=0x20c, WEIGHT_LO=0x210, WEIGHT_HI=0x214,
       RESULT_LO=0x218, RESULT_HI=0x21c, DIMENSIONS=0x220, CYCLES=0x224,
       READ_BEATS=0x228, WRITE_BEATS=0x22c, READ_WAIT=0x230, COMPUTE_STALLS=0x234, ACK=0x238, FORMAT=0x23c,
       SCALING=0x240 };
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
static uint32_t output_element(volatile uint32_t *output,uint32_t index,uint32_t bf16) {
    return bf16 ? (output[index/2]>>((index%2)*16))&0xffff : output[index];
}
static void fixture(const char *path,uint64_t weight_offset,uint64_t scale_offset) {
    const char *name=strrchr(path,'/'); name=name ? name+1 : path;
    for (const char *p=name;*p;p++) require(isalnum((unsigned char)*p)||*p=='_'||*p=='.'||*p=='-',"Invalid fixture filename");
    FILE *f=fopen(path,"rb");
    if (!f) fail("open matrix fixture");
    unsigned char header[40];
    const char *magic=BITNET_MODEL_ABI==2 ? "BNTMVM4" : "BNTMVM3";
    require(fread(header,1,sizeof header,f)==sizeof header && !memcmp(header,magic,8),"Wrong fixture header/model ABI");
    uint32_t cols=le32(header+8),rows=le32(header+12),abytes=le32(header+16),wbytes=le32(header+20);
    uint32_t expected_errors=le32(header+24);
    uint32_t format=le32(header+28),int16_mode=format&1,bf16_output=(format>>1)&1;
    uint32_t bf16_input=(format>>2)&1;
    uint32_t shift=le32(header+32),scale=le32(header+36);
    require(format<=7 && shift<=511 && scale<=65535 && cols && cols<=6912 && !(cols%64) && rows && rows<=6912 &&
            abytes==cols*((int16_mode||bf16_input)+1) &&
            wbytes==rows*(BITNET_MODEL_ABI==2 ? ((cols+79)/80)*16 : cols/4) &&
            !(expected_errors&~448u),"Invalid fixture dimensions/flags");
    require(!int16_mode || (rd(8)&16),"Firmware lacks int16 coefficient support");
    require(!bf16_output || (rd(8)&32),"Firmware lacks BF16 output scaling");
    require(!bf16_input || (rd(8)&64),"Firmware lacks BF16 input quantization");
    // Deliberately cross page boundaries, with output outside both input spans.
    uint32_t aoffset=4096-16;
    uint32_t woffset=(aoffset+abytes+4095)/4096*4096+4096-16;
    uint32_t roffset=(woffset+wbytes+4095)/4096*4096+4096-16;
    uint32_t elements_per_beat=bf16_output ? 8 : 4;
    uint32_t rbytes=(rows+elements_per_beat-1)/elements_per_beat*16;
    require((uint64_t)roffset+rbytes+16<=BITNET_SCRATCH_BYTES,"Fixture exceeds scratch allocation");
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) &&
            (!(rd(8)&128) || !(rd(0x304)&1)) &&
            (!(rd(8)&512) || !(rd(0x404)&1)),
            "DDR engine still active; reload firmware before testing");
    copy_payload(f,scratch+aoffset/4,abytes);
    uint64_t weight_address=BITNET_SCRATCH_BASE+woffset;
    if (resident) {
        require(!(weight_offset%16) && weight_offset<BITNET_MODEL_BYTES && wbytes<=BITNET_MODEL_BYTES-weight_offset &&
                !(scale_offset%2) && scale_offset<=BITNET_MODEL_BYTES-2,"Resident tensor bounds/alignment invalid");
        // Consume and compare fixture weights, but leave the resident model in place.
        unsigned char buffer[16384];
        for (uint32_t offset=0;offset<wbytes;) {
            uint32_t count=wbytes-offset<sizeof buffer ? wbytes-offset : sizeof buffer;
            require(fread(buffer,1,count,f)==count,"Truncated resident weight reference");
            for (uint32_t i=0;i<count;i+=4)
                require(resident[(weight_offset+offset+i)/4]==le32(buffer+i),"Resident weights differ from fixture");
            offset+=count;
        }
        weight_address=BITNET_DDR_BASE+weight_offset;
        if (bf16_output) {
            uint32_t resident_scale=(resident[scale_offset/4]>>((scale_offset%4)*8))&65535;
            require(resident_scale==scale,"Resident weight scale differs from fixture");
            scale=resident_scale;
        }
    } else copy_payload(f,scratch+woffset/4,wbytes);
    uint32_t *expected=malloc(rows*sizeof *expected);
    if (!expected) fail("allocate reference results");
    for (uint32_t i=0;i<rows;i++) {
        unsigned char word[4];
        require(fread(word,1,4,f)==4,"Missing reference row");
        expected[i]=le32(word);
        require(!bf16_output || expected[i]<=65535,"BF16 expected result has upper bits set");
    }
    require(fgetc(f)==EOF && !ferror(f),"Trailing fixture data/read error");
    fclose(f);
    volatile uint32_t *output=scratch+roffset/4;
    for (int i=-4;i<(int)(rbytes/4)+4;i++) output[i]=0xa55a1234;
    barrier();
    address(ACT_LO,BITNET_SCRATCH_BASE+aoffset); address(WEIGHT_LO,weight_address);
    address(RESULT_LO,BITNET_SCRATCH_BASE+roffset); wr(DIMENSIONS,cols|(rows<<16));
    if (rd(8)&16) wr(FORMAT,format);
    if (rd(8)&32) wr(SCALING,(scale<<16)|shift);
    wr(ACK,1); enable_irq();
    double start=now(); wr(CMD,1); (void)wait_irq(); double elapsed=now()-start;
    uint32_t status=rd(STATUS),cycles=rd(CYCLES),rbeats=rd(READ_BEATS),wbeats=rd(WRITE_BEATS);
    if (status!=(2|(expected_errors<<2))) {
        fprintf(stderr,"%s: status=%08x expected=%08x\n",name,status,2|(expected_errors<<2));
        fail("Matrix command error");
    }
    uint32_t partitions=rows>elements_per_beat ? 2 : 1;
    uint32_t left_rows=partitions==2 ? ((rows/2+elements_per_beat-1)/elements_per_beat)*elements_per_beat : rows;
    uint32_t largest_rows=left_rows>rows-left_rows ? left_rows : rows-left_rows;
    require((rd(IRQ_STATUS)&8) && rbeats==partitions*(abytes/16)+wbytes/16 &&
            wbeats==rbytes/16 && cycles>=largest_rows*(wbytes/rows)/16,
            "Matrix IRQ/counters wrong");
    barrier();
    for (uint32_t i=0;i<rows;i++) {
        uint32_t got=output_element(output,i,bf16_output);
        if (got!=expected[i]) {
            fprintf(stderr,"%s row %u: got %" PRId32 " expected %" PRId32 "\n",name,i,(int32_t)got,(int32_t)expected[i]);
            fail("Matrix row differs from independent checkpoint reference");
        }
    }
    for (uint32_t i=rows;i<rbytes/(bf16_output ? 2 : 4);i++) require(output_element(output,i,bf16_output)==0,"Matrix output padding not zero");
    for (int i=0;i<4;i++) require(output[i-4]==0xa55a1234 && output[rbytes/4+i]==0xa55a1234,"Matrix output canary damaged");
    free(expected);
    double terms=(double)cols*rows*rd(12)/cycles/1e9;
    printf("PASS: %s %ux%u, %u cycles, %.3f Gterms/s, errors=%u\n",name,rows,cols,cycles,terms,expected_errors);
    fprintf(results,"%s{\"fixture\":\"%s\",\"rows\":%u,\"cols\":%u,\"cycles\":%u,\"read_beats\":%u,"
            "\"write_beats\":%u,\"read_wait\":%u,\"compute_stalls\":%u,\"Gterms_s\":%.6f,"
            "\"errors\":%u,\"host_seconds\":%.9f,\"activation_bits\":%u,\"output_bits\":%u,\"activation_format\":\"%s\","
            "\"weight_address\":%" PRIu64 ",\"weight_storage\":\"%s\",\"scale_from_resident\":%s}",records++ ? ",\n" : "",name,rows,cols,cycles,rbeats,wbeats,
            rd(READ_WAIT),rd(COMPUTE_STALLS),terms,expected_errors,elapsed,8*((int16_mode||bf16_input)+1),bf16_output ? 16 : 32,
            bf16_input ? "bf16" : int16_mode ? "int16" : "int8",weight_address,resident ? "model" : "scratch",
            resident && bf16_output ? "true" : "false");
    wr(ACK,1); require(!(rd(IRQ_STATUS)&8),"Matrix IRQ did not clear");
}
int main(int argc,char **argv) {
    if (argc<3) { fprintf(stderr,"Usage: %s results.json [--resident model.bin offsets.txt] fixture.bin...\n",argv[0]); return EXIT_FAILURE; }
    int first_fixture=2;
    FILE *offsets=NULL;
    double model_verify_seconds=0;
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&12)==12,"Matrix/DDR firmware missing");
    require(!(rd(STATUS)&1) && !(rd(0x104)&1) &&
            (!(rd(8)&128) || !(rd(0x304)&1)) &&
            (!(rd(8)&512) || !(rd(0x404)&1)),
            "Abandoned DDR command; reload before testing");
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
    if (!results) fail("open matrix results");
    fprintf(results,"{\"clock_hz\":%u,\"resident_model\":%s,\"model_verify_seconds\":%.9f,\"records\":[\n",
            rd(12),resident ? "true" : "false",model_verify_seconds);
    wr(IRQ_ENABLE,8);
    for (int i=first_fixture;i<argc;i++) {
        uint64_t weight_offset=0,scale_offset=0;
        if (offsets) require(fscanf(offsets,"%" SCNu64 " %" SCNu64,&weight_offset,&scale_offset)==2,"Missing resident tensor offsets");
        fixture(argv[i],weight_offset,scale_offset);
    }
    if (offsets) {
        char extra[2]; require(fscanf(offsets,"%1s",extra)==EOF && !ferror(offsets),"Extra resident tensor offsets");
        fclose(offsets);
    }
    wr(IRQ_ENABLE,0);
    fprintf(results,"\n],\"passed\":true}\n");
    if (fclose(results)) fail("write matrix results");
    unmap_reserved_scratch(scratch);
    if (resident) unmap_reserved_region(resident,BITNET_MODEL_BYTES);
    close_control();
    printf("PASS: %u DDR matrix-vector fixtures\n",records);
    return EXIT_SUCCESS;
}
