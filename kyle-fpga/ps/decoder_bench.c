// Send token IDs only. Every expected embedding/layer/cache value is read-only
// comparison data; the PS performs no transformer arithmetic.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { CMD=0x600, STATUS=0x604, TOKEN=0x608, POSITION=0x60c, CYCLES=0x610,
       STAGES=0x614, PREFIX=0x618, DETAIL=0x61c, ACK=0x628,
       WORDS=1280, HIDDEN_WORDS=32*WORDS, PAYLOAD_WORDS=60160,
       PING=0x40000, PONG=0x42000, RESULT=0x44000 };
static uint32_t expected[5][PAYLOAD_WORDS],actual[32][WORDS],tokens[5];
static uint32_t next_slot[30][2][5][64];
static volatile uint32_t *scratch,*cache;
static unsigned compared,errors,missed,records;
static FILE *results;
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void load_fixture(const char *path,unsigned pos) {
    FILE *f=fopen(path,"rb"); if(!f) fail("open decoder fixture");
    unsigned char h[32],word[4];
    require(fread(h,1,32,f)==32 && !memcmp(h,"BNTDEC1\0",8),"Decoder fixture header");
    tokens[pos]=le32(h+8);
    require(tokens[pos]<128256 && le32(h+12)==pos && le32(h+16)==32 &&
            le32(h+20)==30 && le32(h+24)==2560 && !le32(h+28),"Decoder fixture geometry");
    for(unsigned i=0;i<PAYLOAD_WORDS;i++) {
        require(fread(word,1,4,f)==4,"Truncated decoder fixture"); expected[pos][i]=le32(word);
    }
    require(fgetc(f)==EOF && !ferror(f),"Trailing decoder fixture bytes"); fclose(f);
}
static void idle(void) {
    require(!(rd(STATUS)&1) && !(rd(0x504)&1) && !(rd(0x104)&1) &&
            !(rd(0x204)&1) && !(rd(0x304)&1) && !(rd(0x404)&1),"Decoder/DMA still active");
}
static void command(unsigned clear,unsigned error) {
    idle(); wr(ACK,1); enable_irq(); wr(CMD,clear ? 3 : 1); (void)wait_irq();
    require(rd(STATUS)==(2|(error<<3)) && rd(0x18)==128 && !rd(DETAIL),"Decoder clear/descriptor status");
    idle(); wr(ACK,1);
}
static unsigned reject_descriptors(void) {
    const unsigned cases[][3]={{128256,0,1},{0xffffffff,0,1},{0,4096,1},{0,8191,1},{0,1,2}};
    const unsigned counters[]={0x11c,0x228,0x32c,0x434};
    for(unsigned i=0;i<5;i++) {
        unsigned before[4]; for(unsigned c=0;c<4;c++) before[c]=rd(counters[c]);
        wr(TOKEN,cases[i][0]); wr(POSITION,cases[i][1]); command(0,cases[i][2]);
        require(!rd(PREFIX),"Rejected descriptor changed prefix");
        for(unsigned c=0;c<4;c++) require(rd(counters[c])==before[c],"Rejected descriptor issued DMA");
    }
    return 5;
}
static unsigned cache_index(unsigned l,unsigned k,unsigned h,unsigned p,unsigned w) {
    return ((((l*2+k)*5+h)*4096+p)*64+w);
}
static void compare(unsigned pos,unsigned stage,unsigned word,uint32_t got,uint32_t want) {
    compared+=2;
    for(unsigned lane=0;lane<2;lane++) if(((got>>(lane*16))&65535)!=((want>>(lane*16))&65535)) {
        if(errors<16) fprintf(stderr,"Decoder token=%u stage=%u element=%u got=%04x expected=%04x\n",
            pos,stage,word*2+lane,(got>>(lane*16))&65535,(want>>(lane*16))&65535);
        errors++;
    }
}
static void guards(int seed) {
    const unsigned offsets[]={PING,PONG,RESULT};
    for(unsigned b=0;b<3;b++) for(unsigned w=0;w<4;w++) {
        unsigned first=offsets[b]/4-1-w,last=(offsets[b]+5120)/4+w;
        if(seed) scratch[first]=scratch[last]=0xa55a1234;
        else if(scratch[first]!=0xa55a1234 || scratch[last]!=0xa55a1234) errors++;
    }
    for(unsigned w=0;w<4;w++) {
        if(seed) scratch[0x26000/4+w]=0xa55a1234;
        else if(scratch[0x26000/4+w]!=0xa55a1234) errors++;
    }
}
static int fixture(unsigned pos,const char *result_path) {
    idle(); unsigned errors_before=errors,missed_before=missed,compared_before=compared;
    unsigned captured[32]={0},next=0;
    memset(actual,0,sizeof actual);
    // Poison the hidden buffers, never preload expected embeddings.
    for(unsigned b=0;b<3;b++) for(unsigned w=0;w<WORDS;w++) scratch[(PING+b*0x2000)/4+w]=0xa55a1234;
    guards(1);
    for(unsigned l=0;l<30;l++) for(unsigned k=0;k<2;k++) for(unsigned h=0;h<5;h++) for(unsigned w=0;w<64;w++)
        next_slot[l][k][h][w]=cache[cache_index(l,k,h,pos+1,w)];
    barrier(); wr(TOKEN,tokens[pos]); wr(POSITION,pos); wr(ACK,1); enable_irq();
    double start=now(); wr(CMD,1);
    unsigned status;
    do {
        unsigned stages=rd(STAGES),layers=(stages>>8)&63,stage=stages&63;
        if(next<31 && (next ? layers>=next : stage>=1)) {
            // A scheduler delay can miss a buffer's safe read window. Treat it
            // as an unverified capture, never as a numerical hardware failure.
            if(layers!=next) { missed++; next++; continue; }
            unsigned offset=next==0 || !(next&1) ? PING : PONG;
            for(unsigned w=0;w<WORDS;w++) actual[next][w]=scratch[offset/4+w];
            if(((rd(STAGES)>>8)&63)!=next) missed++;
            else captured[next]=1;
            next++;
        }
        status=rd(STATUS);
        require(now()-start<60,"Decoder execution timeout; do not reuse active engines");
    } while(!(status&2));
    (void)wait_irq(); double elapsed=now()-start;
    idle();
    // The final layer output remains stable after normalization completes.
    if(status==2) {
        if(!captured[30]) {
            for(unsigned w=0;w<WORDS;w++) actual[30][w]=scratch[PING/4+w];
            captured[30]=1;
        }
        for(unsigned w=0;w<WORDS;w++) actual[31][w]=scratch[RESULT/4+w];
        captured[31]=1;
    }
    if(status!=2 || rd(DETAIL) || rd(PREFIX)!=pos+1 || rd(0x18)!=128 || ((rd(STAGES)>>8)&63)!=30) errors++;
    for(unsigned s=0;s<32;s++) {
        if(!captured[s]) { errors++; continue; }
        for(unsigned w=0;w<WORDS;w++) compare(pos,s,w,actual[s][w],expected[pos][s*WORDS+w]);
    }
    for(unsigned l=0;l<30;l++) for(unsigned k=0;k<2;k++) for(unsigned h=0;h<5;h++) for(unsigned w=0;w<64;w++) {
        for(unsigned p=0;p<=pos;p++) compare(pos,32+l,((k*5+h)*5+p)*64+w,
            cache[cache_index(l,k,h,p,w)],expected[p][HIDDEN_WORDS+((l*2+k)*5+h)*64+w]);
        if(cache[cache_index(l,k,h,pos+1,w)]!=next_slot[l][k][h][w]) errors++;
    }
    guards(0);
    char *dump=malloc(strlen(result_path)+32); require(dump!=NULL,"allocate decoder dump path");
    snprintf(dump,strlen(result_path)+32,"%s.token%u.bin",result_path,pos);
    FILE *f=fopen(dump,"wb"); if(!f) fail("open decoder output dump");
    require(fwrite(actual,1,sizeof actual,f)==sizeof actual,"write decoder output dump");
    fclose(f); free(dump);
    unsigned ok=errors==errors_before && missed==missed_before;
    fprintf(results,"%s{\"token\":%u,\"position\":%u,\"status\":%u,\"detail\":%u,\"cycles\":%u,"
        "\"host_seconds\":%.9f,\"compared_elements\":%u,\"errors\":%u,\"missed_captures\":%u,\"passed\":%s}",
        records ? ",\n" : "",tokens[pos],pos,status,rd(DETAIL),rd(CYCLES),elapsed,
        compared-compared_before,errors-errors_before,missed-missed_before,ok ? "true" : "false");
    fflush(results); records++; wr(ACK,1);
    printf("%s: decoder position=%u cycles=%u errors=%u missed=%u\n",ok ? "PASS" : "FAIL",pos,
           rd(CYCLES),errors-errors_before,missed-missed_before);
    return ok;
}
int main(int argc,char **argv) {
    if(argc!=8) { fprintf(stderr,"Usage: %s results.json model.bin token0.bin ... token4.bin\n",argv[0]); return EXIT_FAILURE; }
    for(unsigned p=0;p<5;p++) load_fixture(argv[3+p],p);
    FILE *model=fopen(argv[2],"rb"); if(!model) fail("open model image");
    check_model_file(model); open_control(); idle();
    require(rd(0)==0x424e5431 && (rd(8)&2048),"Decoder firmware missing");
    require((((uint64_t)rd(0x624)<<32)|rd(0x620))==BITNET_SCRATCH_BASE+RESULT,"Unexpected decoder output address");
    volatile uint32_t *resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
    double before=compare_model(model,resident,0);
    scratch=map_reserved_scratch(); cache=map_reserved_region(BITNET_MODEL_KV_OFFSET,BITNET_MODEL_KV_BYTES,0);
    results=fopen(argv[1],"w"); if(!results) fail("open decoder results");
    fprintf(results,"{\"clock_hz\":%u,\"capabilities\":%u,\"records\":[\n",rd(12),rd(8));
    wr(0x14,128); command(1,0); unsigned rejected=reject_descriptors();
    for(unsigned p=0;p<5;p++) if(!fixture(p,argv[1])) break;
    command(1,0); wr(0x14,0);
    double after=compare_model(model,resident,0);
    int passed=records==5 && !errors && !missed && compared==985600;
    fprintf(results,"\n],\"rejected_descriptors\":%u,\"compared_elements\":%u,\"errors\":%u,\"missed_captures\":%u,"
        "\"model_verified_bytes\":%llu,\"model_before_seconds\":%.6f,\"model_after_seconds\":%.6f,\"passed\":%s}\n",
        rejected,compared,errors,missed,(unsigned long long)BITNET_MODEL_BYTES,before,after,passed ? "true" : "false");
    fclose(results); fclose(model);
    unmap_reserved_region(resident,BITNET_MODEL_BYTES); unmap_reserved_region(cache,BITNET_MODEL_KV_BYTES);
    unmap_reserved_scratch(scratch); close_control();
    return passed ? EXIT_SUCCESS : EXIT_FAILURE;
}
