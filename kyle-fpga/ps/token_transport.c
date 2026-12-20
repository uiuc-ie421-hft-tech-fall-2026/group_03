// Line protocol for the PS tokenizer/chat frontend. No tensor mapping or math.
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "uio_control.h"
enum { CMD=0x800,STATUS=0x804,APPEND=0x808,OUTPUT=0x80c,LIMIT=0x810,
       APPOS=0x814,PROCESS=0x818,COUNT=0x820,CYCLES=0x824,STOP=0x828,ACK=0x82c,PREFIX=0x830,
       BW_MAGIC=0x900,BW_CYCLES=0x904,BW_FLAGS=0x908,BW_PORT_BASE=0x920,BW_PORT_STRIDE=0x20 };
#define BW_MAGIC_VALUE 0x42575031U
#define DEFAULT_IRQ_TIMEOUT_MS 21600000U
#define MAX_IRQ_TIMEOUT_MS 86400000U
static volatile sig_atomic_t stopping;
static unsigned irq_timeout_ms=DEFAULT_IRQ_TIMEOUT_MS;
static void stop(int signal_number) { (void)signal_number; stopping=1; }
static void error(const char *message) { printf("{\"event\":\"error\",\"message\":\"%s\"}\n",message); }
static int number(char **cursor,unsigned *value) {
    while(**cursor==' ' || **cursor=='\t') (*cursor)++;
    if(**cursor<'0' || **cursor>'9') return 0;
    errno=0;char *end;unsigned long parsed=strtoul(*cursor,&end,10);
    if(errno || parsed>0xffffffffUL || (*end && *end!=' ' && *end!='\t' && *end!='\n' && *end!='\r')) return 0;
    *value=(unsigned)parsed;*cursor=end;return 1;
}
static int end_of_line(const char *cursor) { return strspn(cursor," \t\r\n")==strlen(cursor); }
static int clear(void) {
    if(rd(STATUS)&1) { error("generation is busy");return 0; }
    wr(0x14,512);wr(ACK,1);enable_irq();wr(CMD,3);(void)wait_irq_timeout(10000);
    if(rd(STATUS)!=2 || rd(APPOS) || rd(PROCESS) || rd(PREFIX)) { error("context clear failed");return 0; }
    wr(ACK,1);printf("{\"event\":\"cleared\"}\n");return 1;
}
static void generate(char *cursor) {
    unsigned limit,count,tokens[4096];
    if(!number(&cursor,&limit) || !number(&cursor,&count) || !limit || limit>4096 || count>4096) {
        error("expected generate LIMIT COUNT TOKEN_IDS with limit 1..4096");return;
    }
    for(unsigned i=0;i<count;i++) if(!number(&cursor,&tokens[i]) || tokens[i]>=128256) {
        error("invalid input token list");return;
    }
    if(!end_of_line(cursor)) { error("trailing input");return; }
    unsigned before=rd(APPOS),processed=rd(PROCESS),status=rd(STATUS);
    if((status&13) || before+count>=4096 || before+count<=processed) {
        error("clear fault, consume output, or reset full/empty context before generating");return;
    }
    for(unsigned i=0;i<count;i++) wr(APPEND,tokens[i]);
    require(rd(APPOS)==before+count,"Prompt append failed");
    wr(0x14,512);wr(LIMIT,limit);wr(ACK,1);enable_irq();
    double start=now(),first=0;unsigned received=0;wr(CMD,1);
    for(;;) {
        (void)wait_irq_timeout((int)irq_timeout_ms);
        status=rd(STATUS);
        while(status&8) {
            unsigned token=rd(OUTPUT);received++;
            if(received==1) first=now()-start;
            printf("{\"event\":\"token\",\"id\":%u}\n",token);
            status=rd(STATUS);
        }
        if(status&2) break;
        enable_irq();
    }
    printf("{\"event\":\"done\",\"status\":%u,\"reason\":%u,\"tokens\":%u,\"generated_count\":%u,"
           "\"append_position\":%u,\"processing_position\":%u,\"kv_prefix\":%u,\"cycles_mod_2_32\":%u,"
           "\"clock_hz\":%u,\"last_head_cycles\":%u,\"seconds\":%.9f,\"first_token_seconds\":%.9f,\"stop_requested\":%s",
           status,rd(STOP),received,rd(COUNT),rd(APPOS),rd(PROCESS),rd(PREFIX),rd(CYCLES),rd(12),rd(0x720),now()-start,first,stopping ? "true" : "false");
    // Capability bit 15 gates access: older images may return SLVERR for
    // unknown addresses rather than returning zero.
    if((rd(8)&0x8000U) && rd(BW_MAGIC)==BW_MAGIC_VALUE) {
        unsigned flags=rd(BW_FLAGS);
        printf(",\"bandwidth\":{\"scope\":\"physical_hp_axi_128bit\",\"clock_hz\":%u,"
               "\"window_cycles\":%u,\"beat_bytes\":16,\"counter_overflow\":%s,\"protocol_invalid\":%s,\"ports\":[",
               rd(12),rd(BW_CYCLES),(flags&1) ? "true" : "false",(flags&2) ? "true" : "false");
        for(unsigned p=0;p<4;p++) {
            unsigned base=BW_PORT_BASE+BW_PORT_STRIDE*p;
            printf("%s{\"port\":%u,\"read_beats\":%u,\"write_beats\":%u,"
                   "\"read_backpressure\":%u,\"memory_wait\":%u,\"ar_stall\":%u}",
                   p ? "," : "",p,rd(base),rd(base+4),rd(base+8),rd(base+12),rd(base+16));
        }
        printf("]}");
    }
    printf("}\n");
    wr(ACK,1);
}
static int parse_timeout(const char *text, unsigned *value) {
    if(!*text) return 0;
    for(const char *p=text;*p;p++) if(*p<'0' || *p>'9') return 0;
    errno=0;char *end;unsigned long parsed=strtoul(text,&end,10);
    if(errno || *end || parsed<1000 || parsed>MAX_IRQ_TIMEOUT_MS) return 0;
    *value=(unsigned)parsed;return 1;
}
int main(int argc,char **argv) {
    setvbuf(stdout,NULL,_IOLBF,0);
    if(argc==3 && !strcmp(argv[1],"--irq-timeout-ms"))
        require(parse_timeout(argv[2],&irq_timeout_ms),"IRQ timeout must be decimal milliseconds in 1000..86400000");
    else require(argc==1,"Usage: token_transport [--irq-timeout-ms 1000..86400000]");
    struct sigaction action={0};action.sa_handler=stop;sigemptyset(&action.sa_mask);
    sigaction(SIGINT,&action,NULL);sigaction(SIGTERM,&action,NULL);
    // A disconnected frontend must not terminate this process before it drains
    // in-flight PL work. Subsequent writes may fail, but hardware remains owned.
    signal(SIGPIPE,SIG_IGN);
    open_generation_control();
    require(rd(0)==0x424e5431 && (rd(8)&8192),"Autonomous generation firmware missing");
    printf("{\"event\":\"ready\",\"capacity\":4096,\"append_position\":%u,\"processing_position\":%u}\n",rd(APPOS),rd(PROCESS));
    char *line=NULL;size_t size=0;
    while(!stopping && getline(&line,&size,stdin)>=0) {
        if(!strncmp(line,"generate ",9)) generate(line+9);
        else if(!strncmp(line,"clear",5) && end_of_line(line+5)) (void)clear();
        else if(!strncmp(line,"quit",4) && end_of_line(line+4)) break;
        else error("expected clear, generate, or quit");
    }
    free(line);
    // Normal exit releases retained context; no child is active here.
    if(!(rd(STATUS)&1)) (void)clear();
    wr(0x14,0);close_control();return EXIT_SUCCESS;
}
