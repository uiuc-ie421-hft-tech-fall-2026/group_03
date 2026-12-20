// Physical FIFO regression. PS transports token IDs only; all inference is PL.
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "uio_control.h"
enum { CMD=0x800, STATUS=0x804, APPEND=0x808, OUTPUT=0x80c, LIMIT=0x810,
       APPOS=0x814, PROCESS=0x818, COUNT=0x820, STOP=0x828, ACK=0x82c, PREFIX=0x830 };
enum { REQUESTED=32, DEPTH=16 };
static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping=1; }
static void pause_poll(void) {
    struct timespec delay={0,1000000};
    nanosleep(&delay,NULL);
}
static void clear(void) {
    require(!(rd(STATUS)&1),"Cannot clear active generation");
    wr(ACK,1);wr(CMD,3);
    double deadline=now()+10;
    while(!(rd(STATUS)&2) && now()<deadline) pause_poll();
    require(rd(STATUS)==2 && !rd(APPOS) && !rd(PROCESS) && !rd(PREFIX),"Clear failed");
    wr(ACK,1);
}
typedef struct { unsigned status,count,append,process,prefix; } Snapshot;
static Snapshot snapshot(void) {
    Snapshot s={rd(STATUS),rd(COUNT),rd(APPOS),rd(PROCESS),rd(PREFIX)};
    return s;
}
static int stalled(Snapshot s,unsigned prompt) {
    return s.status==0x109 && s.count==DEPTH && s.append==prompt+DEPTH &&
        s.process==s.append && s.prefix==s.process;
}
static void print_snapshot(Snapshot s) {
    printf("{\"status\":%u,\"generated_count\":%u,\"append_position\":%u,"
           "\"processing_position\":%u,\"kv_prefix\":%u}",
           s.status,s.count,s.append,s.process,s.prefix);
}
static int run(const unsigned *prompt,unsigned count,int hold,unsigned output[REQUESTED]) {
    clear();
    for(unsigned i=0;i<count;i++) wr(APPEND,prompt[i]);
    require(rd(APPOS)==count,"Prompt append failed");
    wr(LIMIT,REQUESTED);wr(CMD,1);
    double start=now(),deadline=start+300,held_seconds=0;
    Snapshot before={0},after={0};int full=0,stable=0;
    if(hold) {
        do {
            before=snapshot();
            if(stalled(before,count)) { full=1;break; }
            if(before.status&0xf6) break;
            pause_poll();
        } while(!stopping && now()<deadline);
        if(full) {
            double held=now();stable=1;
            do {
                after=snapshot();
                if(!stalled(after,count)) stable=0;
                pause_poll();
            } while(!stopping && now()-held<2.0);
            held_seconds=now()-held;
            stable=stable && held_seconds>=2.0;
        }
    }
    // Even a failed hold or interruption drains accepted work before cleanup.
    unsigned received=0,status;
    for(;;) {
        status=rd(STATUS);
        while(status&8) {
            unsigned token=rd(OUTPUT);
            if(received<REQUESTED) output[received]=token;
            received++;status=rd(STATUS);
        }
        if(status&2) break;
        require(now()<deadline,"Generation timeout; inspect hardware before reuse");
        pause_poll();
    }
    Snapshot done=snapshot();unsigned reason=rd(STOP);
    int passed=status==258 && reason==2 && received==REQUESTED && done.count==received &&
        done.append==count+received && done.process+1==done.append && done.prefix==done.process &&
        (!hold || (full && stable));
    printf("{\"event\":\"run\",\"hold\":%s,\"passed\":%s,\"seconds\":%.6f,"
           "\"held_seconds\":%.6f,\"before\":",hold?"true":"false",passed?"true":"false",now()-start,held_seconds);
    print_snapshot(before);printf(",\"after\":");print_snapshot(after);
    printf(",\"done\":");print_snapshot(done);
    printf(",\"reason\":%u,\"received\":%u,\"tokens\":[",reason,received);
    for(unsigned i=0;i<received && i<REQUESTED;i++) printf("%s%u",i?",":"",output[i]);
    printf("]}\n");
    clear();return passed;
}
int main(int argc,char **argv) {
    require(argc==2,"Usage: generation_backpressure PROMPT_IDS.txt (whitespace-separated decimal IDs)");
    FILE *file=fopen(argv[1],"r");if(!file) fail("Open prompt");
    unsigned prompt[256],count=0;char word[80];
    while(fscanf(file,"%79s",word)==1) {
        require(count<256 && strspn(word,"0123456789")==strlen(word) && strlen(word)<=6,"Invalid prompt");
        unsigned token=(unsigned)strtoul(word,NULL,10);require(token<128256,"Invalid token ID");
        prompt[count++]=token;
    }
    require(!ferror(file) && count>0,"Read prompt");fclose(file);
    setvbuf(stdout,NULL,_IOLBF,0);
    struct sigaction action={0};action.sa_handler=stop;sigemptyset(&action.sa_mask);
    sigaction(SIGINT,&action,NULL);sigaction(SIGTERM,&action,NULL);signal(SIGPIPE,SIG_IGN);
    open_generation_control();require(rd(0)==0x424e5431 && (rd(8)&8192),"Generation firmware missing");
    wr(0x14,0); // Polling makes withholding output reads independent of IRQ delivery.
    unsigned normal[REQUESTED]={0},held[REQUESTED]={0};
    int baseline=run(prompt,count,0,normal);
    int held_ok=!stopping && run(prompt,count,1,held);
    int equal=!memcmp(normal,held,sizeof normal);
    int passed=baseline && held_ok && equal && !stopping;
    printf("{\"event\":\"result\",\"passed\":%s,\"tokens_equal\":%s,\"requested\":%u,\"fifo_depth\":%u}\n",
           passed?"true":"false",equal?"true":"false",REQUESTED,DEPTH);
    close_control();return passed?EXIT_SUCCESS:EXIT_FAILURE;
}
