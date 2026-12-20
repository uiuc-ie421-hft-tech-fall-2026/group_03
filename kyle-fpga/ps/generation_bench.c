// Prompt submission and token collection only; PL schedules all inference.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"
enum { CMD=0x800,STATUS=0x804,APPEND=0x808,OUTPUT=0x80c,LIMIT=0x810,
       APPOS=0x814,PROCESS=0x818,PROMPT=0x81c,COUNT=0x820,CYCLES=0x824,STOP=0x828,ACK=0x82c,PREFIX=0x830 };
static uint32_t prompt[5],expected[8],hidden[1280];
static FILE *results;
static unsigned records,errors;
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void load(const char *path) {
    FILE *f=fopen(path,"rb");if(!f) fail("open generation fixture");
    unsigned char h[32],w[4];
    require(fread(h,1,32,f)==32 && !memcmp(h,"BNTGEN1\0",8) && le32(h+8)==5 &&
            le32(h+12)==8 && le32(h+16)==2560 && !le32(h+20) && !le32(h+24) && !le32(h+28),"Generation fixture header");
    for(unsigned i=0;i<1293;i++) {
        require(fread(w,1,4,f)==4,"Truncated generation fixture");uint32_t value=le32(w);
        if(i<13) require(value<128256,"Generation fixture token range");
        if(i<5) prompt[i]=value;else if(i<13) expected[i-5]=value;else hidden[i-13]=value;
    }
    require(fgetc(f)==EOF && !ferror(f),"Trailing generation fixture data");fclose(f);
}
static void clear(void) {
    require(!(rd(STATUS)&1),"Generation still busy; drain output before clear");
    wr(ACK,1);enable_irq();wr(CMD,3);double start=now();
    while(!(rd(STATUS)&2)) require(now()-start<5,"Generation clear timeout");
    (void)wait_irq();
    require(rd(STATUS)==2 && !rd(APPOS) && !rd(PROCESS) && !rd(PREFIX) && !rd(COUNT) &&
            rd(0x18)==512,"Generation clear state/IRQ");
    wr(ACK,1);
}
static void append(uint32_t token) {
    require(!(rd(STATUS)&13) && token<128256 && rd(APPOS)<4096,"Cannot append generation token");
    unsigned before=rd(APPOS);wr(APPEND,token);
    require(rd(APPOS)==before+1,"Generation append rejected");
}
static void run(unsigned scenario,unsigned first,unsigned count,unsigned boundary,unsigned slow) {
    unsigned got[8],received=0,local=0,interrupts=0;
    double start=now(),first_seconds=0;
    wr(LIMIT,count);wr(ACK,1);enable_irq();wr(CMD,1);
    for(;;) {
        (void)wait_irq_timeout(120000);interrupts++;
        // Drain all presently available output; checking level before rearming
        // also handles a token arriving concurrently with the final read.
        uint32_t status=rd(STATUS);
        while(status&8) {
            uint32_t token=rd(OUTPUT);
            if(!received) first_seconds=now()-start;
            if(received<count) got[received]=token;
            if(received>=count || token!=expected[first+received]) local++;
            received++;status=rd(STATUS);
            if(slow) { struct timespec pause={.tv_sec=0,.tv_nsec=20000000};nanosleep(&pause,NULL); }
        }
        if(status&2) break;
        require(now()-start<120,"Autonomous generation timeout; do not reuse active hardware");
        enable_irq();
    }
    double elapsed=now()-start;
    unsigned status=rd(STATUS),cycles=rd(CYCLES);
    if(status!=258 || received!=count || rd(STOP)!=2 || rd(COUNT)!=count ||
       rd(PROMPT)!=boundary || rd(APPOS)!=boundary+count || rd(PROCESS)!=boundary+count-1 ||
       rd(PREFIX)!=boundary+count-1 || rd(0x18)!=512) local++;
    fprintf(results,"%s{\"scenario\":%u,\"first_reference_output\":%u,\"requested\":%u,\"tokens\":[",
            records ? ",\n" : "",scenario,first,count);
    for(unsigned i=0;i<received && i<count;i++) fprintf(results,"%s%u",i ? "," : "",got[i]);
    fprintf(results,"],\"status\":%u,\"cycles\":%u,\"host_seconds\":%.9f,\"first_token_seconds\":%.9f,"
            "\"interrupts\":%u,\"append_position\":%u,\"processing_position\":%u,\"kv_prefix\":%u,\"prompt_boundary\":%u,\"errors\":%u}",
            status,cycles,elapsed,first_seconds,interrupts,rd(APPOS),rd(PROCESS),rd(PREFIX),rd(PROMPT),local);
    fflush(results);records++;errors+=local;wr(ACK,1);
    printf("%s: autonomous scenario=%u outputs=%u cycles=%u errors=%u\n",local ? "FAIL" : "PASS",scenario,received,cycles,local);
}
static unsigned capture(unsigned scenario,const char *path,volatile uint32_t *scratch) {
    uint32_t actual[1280];unsigned mismatches=0;
    for(unsigned i=0;i<1280;i++) {
        actual[i]=scratch[0x44000/4+i];
        for(unsigned lane=0;lane<2;lane++) if(((actual[i]>>(lane*16))&65535)!=((hidden[i]>>(lane*16))&65535)) mismatches++;
    }
    size_t n=strlen(path)+40;char *name=malloc(n);require(name!=NULL,"allocate generation capture path");
    snprintf(name,n,"%s.scenario%u.bin",path,scenario);FILE *f=fopen(name,"wb");if(!f) fail("open hidden capture");
    require(fwrite(actual,1,sizeof actual,f)==sizeof actual && !fclose(f),"write hidden capture");free(name);
    errors+=mismatches;return mismatches;
}
int main(int argc,char **argv) {
    if(argc!=4) { fprintf(stderr,"Usage: %s results.json model.bin sequence.bin\n",argv[0]);return EXIT_FAILURE; }
    load(argv[3]);FILE *model=fopen(argv[2],"rb");if(!model) fail("open model image");
    check_model_file(model);open_control();require(rd(0)==0x424e5431 && (rd(8)&8192),"Autonomous generation firmware missing");
    volatile uint32_t *resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
    volatile uint32_t *scratch=map_reserved_scratch();
    double before=compare_model(model,resident,0);results=fopen(argv[1],"w");if(!results) fail("open generation results");
    fprintf(results,"{\"capabilities\":%u,\"clock_hz\":%u,\"records\":[\n",rd(8),rd(12));
    wr(0x14,512);unsigned hidden_errors=0;
    for(unsigned scenario=0;scenario<3;scenario++) {
        clear();for(unsigned i=0;i<5;i++) append(prompt[i]);
        if(scenario==0) run(scenario,0,8,5,0);
        else if(scenario==1) { run(scenario,0,4,5,1);run(scenario,4,4,9,0); }
        else { run(scenario,0,3,5,0);append(expected[3]);run(scenario,4,4,9,0); }
        hidden_errors+=capture(scenario,argv[1],scratch);
        if(errors) break;
    }
    clear();wr(0x14,0);double after=compare_model(model,resident,0);
    fprintf(results,"\n],\"errors\":%u,\"hidden_errors\":%u,\"model_verified_bytes\":%llu,"
            "\"model_before_seconds\":%.6f,\"model_after_seconds\":%.6f,\"passed\":%s}\n",
            errors,hidden_errors,(unsigned long long)BITNET_MODEL_BYTES,before,after,!errors && records==5 ? "true" : "false");
    require(!fclose(results),"close generation results");fclose(model);
    unmap_reserved_scratch(scratch);unmap_reserved_region(resident,BITNET_MODEL_BYTES);close_control();
    return !errors && records==5 ? EXIT_SUCCESS : EXIT_FAILURE;
}
