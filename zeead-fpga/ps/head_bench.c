// Standalone physical LM-head verification: PS copies inputs and compares
// fixtures; all logit arithmetic and token selection execute in PL.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"

enum { VOCAB=128256, HIDDEN=2560, OUTPUT=0x100000,
       CMD=0x700, STATUS=0x704, ACK=0x73c };
static uint32_t hidden[HIDDEN/2],expected[VOCAB/2],actual[VOCAB/2];
static unsigned selected, selected_logit;
static unsigned input_offset=0x80000, prompt[4096], prompt_count, position, decoder_cycles;
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void load(const char *path) {
    FILE *f=fopen(path,"rb"); if(!f) fail("open head fixture");
    unsigned char header[32],word[4];
    require(fread(header,1,32,f)==32 && !memcmp(header,"BNTHED1\0",8),"Head fixture header");
    require(le32(header+8)==HIDDEN && le32(header+12)==VOCAB &&
            le32(header+16)<VOCAB && le32(header+20)<=65535 &&
            !le32(header+24) && !le32(header+28),"Head fixture geometry");
    selected=le32(header+16); selected_logit=le32(header+20);
    for(unsigned i=0;i<(HIDDEN+VOCAB)/2;i++) {
        require(fread(word,1,4,f)==4,"Truncated head fixture");
        if(i<HIDDEN/2) hidden[i]=le32(word);
        else expected[i-HIDDEN/2]=le32(word);
    }
    require(fgetc(f)==EOF && !ferror(f),"Trailing head fixture bytes"); fclose(f);
}
static void idle(void) {
    const unsigned statuses[]={0x104,0x204,0x304,0x404,0x504,0x604,STATUS};
    for(unsigned i=0;i<sizeof statuses/sizeof *statuses;i++)
        require(!(rd(statuses[i])&1),"DMA or parent engine still active");
}
static void address(unsigned reg,uint64_t value) { wr(reg,(uint32_t)value); wr(reg+4,value>>32); }
static void decoder(unsigned token,int clear) {
    idle(); wr(0x14,128); wr(0x628,1); wr(0x608,token); wr(0x60c,position);
    enable_irq(); wr(0x600,clear ? 3 : 1); double start=now();
    while(!(rd(0x604)&2)) require(now()-start<60,"Decoder timeout; do not reuse active engines");
    (void)wait_irq(); idle();
    require(rd(0x604)==2 && !rd(0x61c) && rd(0x18)==128,"Decoder execution failed");
    if(clear) position=0; else { position++; decoder_cycles=rd(0x610); }
    require(rd(0x618)==position,"Decoder KV prefix mismatch");
    wr(0x628,1); wr(0x14,256);
}
static void run(unsigned capture) {
    idle(); wr(ACK,1); enable_irq(); wr(CMD,1|(capture<<1));
    double start=now();
    while(!(rd(STATUS)&2)) require(now()-start<60,"Head timeout; do not reuse active engines");
    (void)wait_irq(); idle();
    require(rd(0x18)==256,"Head completion IRQ source");
}
int main(int argc,char **argv) {
    unsigned head_ports=0;
    if(argc>1 && !strcmp(argv[1],"--head-ports")) {
        if(argc<3 || strlen(argv[2])!=1 || argv[2][0]<'1' || argv[2][0]>'4') {
            fprintf(stderr,"--head-ports requires an integer from 1 to 4\n");
            return EXIT_FAILURE;
        }
        head_ports=(unsigned)(argv[2][0]-'0'); argv+=2; argc-=2;
    }
    if(argc>2 && !strcmp(argv[1],"--prompt")) {
        FILE *f=fopen(argv[2],"rb"); if(!f) fail("open prompt tokens");
        unsigned char h[12],word[4];
        require(fread(h,1,12,f)==12 && !memcmp(h,"BNTPRM1\0",8),"Prompt header");
        prompt_count=le32(h+8); require(prompt_count && prompt_count<4096,"Prompt length");
        for(unsigned i=0;i<prompt_count;i++) {
            require(fread(word,1,4,f)==4,"Truncated prompt"); prompt[i]=le32(word);
            require(prompt[i]<VOCAB,"Prompt token range");
        }
        require(fgetc(f)==EOF && !ferror(f),"Trailing prompt bytes"); fclose(f);
        input_offset=0x44000; argv+=2; argc-=2;
    }
    if(argc<4) { fprintf(stderr,"Usage: head_bench [--head-ports 1..4] [--prompt tokens.bin] results.json model.bin fixture.bin ...\n"); return EXIT_FAILURE; }
    FILE *model=fopen(argv[2],"rb"); if(!model) fail("open model image");
    check_model_file(model); open_control();
    require(rd(0)==0x424e5431 && (rd(8)&8191)==8191,"Full decoder/head firmware missing");
    if(!head_ports) head_ports=(rd(8)&16384) ? 2 : 1;
    require(!!(rd(8)&16384)==(head_ports>1),"Head port count disagrees with parallel-head capability");
    idle();
    if(prompt_count) {
        require(prompt_count+(unsigned)(argc-4)<=4096,"Generation exceeds context");
        require((((uint64_t)rd(0x624)<<32)|rd(0x620))==BITNET_SCRATCH_BASE+input_offset,"Decoder result address");
    }
    volatile uint32_t *resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
    double before=compare_model(model,resident,0);
    volatile uint32_t *scratch=map_reserved_scratch();
    FILE *out=fopen(argv[1],"w"); if(!out) fail("open head results");
    unsigned errors=0,records=0,compared=0;
    fprintf(out,"{\"clock_hz\":%u,\"capabilities\":%u,\"decoder_chained\":%s,\"records\":[\n",rd(12),rd(8),prompt_count ? "true" : "false");
    wr(0x14,256);
    address(0x708,BITNET_SCRATCH_BASE+input_offset); address(0x710,BITNET_SCRATCH_BASE+OUTPUT);
    wr(0x718,0); wr(0x71c,0); run(1);
    require(rd(STATUS)==6 && !rd(0x72c) && !rd(0x730) && !rd(0x734) &&
            rd(0x724)==0xffffffff,"Rejected empty descriptor issued traffic or selected a token");
    wr(ACK,1); wr(0x71c,VOCAB);
    if(prompt_count) {
        decoder(0,1);
        for(unsigned i=0;i<prompt_count;i++) decoder(prompt[i],0);
    }
    unsigned next_token=0;
    for(int fixture=3;fixture<argc;fixture++) {
        if(prompt_count && fixture>3) decoder(next_token,0);
        load(argv[fixture]);
        for(unsigned capture=1;;capture=0) {
            idle();
            if(!prompt_count) for(unsigned i=0;i<HIDDEN/2;i++) scratch[input_offset/4+i]=hidden[i];
            for(unsigned i=0;i<VOCAB/2;i++) scratch[OUTPUT/4+i]=0xa55a1234;
            scratch[input_offset/4-1]=scratch[(input_offset+HIDDEN*2)/4]=0xdeadbeef;
            scratch[OUTPUT/4-1]=scratch[(OUTPUT+VOCAB*2)/4]=0xdeadbeef;
            barrier(); double start=now(); run(capture); double elapsed=now()-start;
            unsigned local=0;
            if(rd(STATUS)!=2 || rd(0x738) || rd(0x724)!=selected || rd(0x728)!=selected_logit ||
               rd(0x734)!=VOCAB || rd(0x72c)!=(VOCAB+head_ports)*320 || rd(0x730)!=(capture ? VOCAB/8 : 0)) local++;
            for(unsigned i=0;i<VOCAB/2;i++) {
                actual[i]=scratch[OUTPUT/4+i];
                uint32_t want=capture ? expected[i] : 0xa55a1234;
                for(unsigned lane=0;lane<2;lane++) if(((actual[i]>>(lane*16))&65535)!=((want>>(lane*16))&65535)) local++;
            }
            if(capture) compared+=VOCAB;
            for(unsigned i=0;i<HIDDEN/2;i++) if(scratch[input_offset/4+i]!=hidden[i]) local++;
            if(scratch[input_offset/4-1]!=0xdeadbeef || scratch[(input_offset+HIDDEN*2)/4]!=0xdeadbeef ||
               scratch[OUTPUT/4-1]!=0xdeadbeef || scratch[(OUTPUT+VOCAB*2)/4]!=0xdeadbeef) local++;
            if(capture) {
                size_t n=strlen(argv[1])+48; char *path=malloc(n); require(path!=NULL,"allocate capture path");
                snprintf(path,n,"%s.fixture%d.bin",argv[1],fixture-3);
                FILE *dump=fopen(path,"wb"); if(!dump) fail("open head capture");
                require(fwrite(actual,1,sizeof actual,dump)==sizeof actual && !fclose(dump),"write head capture");
                if(prompt_count) {
                    snprintf(path,n,"%s.fixture%d.hidden.bin",argv[1],fixture-3);
                    dump=fopen(path,"wb"); if(!dump) fail("open decoder hidden capture");
                    uint32_t got[HIDDEN/2]; for(unsigned i=0;i<HIDDEN/2;i++) got[i]=scratch[input_offset/4+i];
                    require(fwrite(got,1,sizeof got,dump)==sizeof got && !fclose(dump),"write decoder hidden capture");
                }
                free(path);
            }
            fprintf(out,"%s{\"fixture\":%d,\"capture\":%s,\"status\":%u,\"cycles\":%u,\"host_seconds\":%.9f,"
                    "\"selected_token\":%u,\"selected_logit\":%u,\"read_beats\":%u,\"write_beats\":%u,\"errors\":%u,\"kv_prefix\":%u,\"decoder_cycles\":%u}",
                    records ? ",\n" : "",fixture-3,capture ? "true" : "false",rd(STATUS),rd(0x720),elapsed,
                    rd(0x724),rd(0x728),rd(0x72c),rd(0x730),local,position,decoder_cycles);
            next_token=rd(0x724);
            fflush(out); records++; errors+=local; wr(ACK,1);
            printf("%s: head fixture=%d capture=%u cycles=%u errors=%u\n",local ? "FAIL" : "PASS",fixture-3,capture,rd(0x720),local);
            if(!capture) break;
        }
    }
    if(prompt_count) decoder(0,1);
    wr(0x14,0); double after=compare_model(model,resident,0);
    fprintf(out,"\n],\"compared_logits\":%u,\"errors\":%u,\"model_verified_bytes\":%llu,"
            "\"model_before_seconds\":%.6f,\"model_after_seconds\":%.6f,\"passed\":%s}\n",
            compared,errors,(unsigned long long)BITNET_MODEL_BYTES,before,after,errors ? "false" : "true");
    require(!fclose(out),"close head results"); fclose(model);
    unmap_reserved_region(resident,BITNET_MODEL_BYTES); unmap_reserved_scratch(scratch); close_control();
    return errors ? EXIT_FAILURE : EXIT_SUCCESS;
}
