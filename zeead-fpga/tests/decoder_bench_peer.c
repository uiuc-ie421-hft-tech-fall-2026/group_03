// Test-only transport peer. Replays reference outputs; performs no inference.
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "uio_control.h"
static uint32_t *scratch,*cache;
static uint32_t fixture[5][60160],token[5],queued_token,position,status,stages,prefix;
static int active,mode,fired,stage_reads,compares;
static unsigned irq_enable;
static double ticks;
void fail(const char *s) { fprintf(stderr,"peer FAIL: %s\n",s); exit(3); }
void require(int c,const char *s) { if(!c) fail(s); }
void barrier(void) {}
double now(void) { return ticks+=0.00001; }
void enable_irq(void) {}
uint32_t wait_irq(void) { require(status&2,"wait before completion"); return 1; }
static void advance(void) {
    if(stages<30) {
        stages++;
        memcpy(scratch+(stages%2 ? 0x42000 : 0x40000)/4,fixture[position]+stages*1280,5120);
        if(mode==1 && position==0 && stages==1) scratch[0x42000/4]^=1;
        unsigned l=stages-1;
        for(unsigned k=0;k<2;k++) for(unsigned h=0;h<5;h++)
            memcpy(cache+(((l*2+k)*5+h)*4096+position)*64,
                   fixture[position]+40960+((l*2+k)*5+h)*64,256);
    } else {
        memcpy(scratch+0x44000/4,fixture[position]+31*1280,5120);
        if(mode==3 && position==0) scratch[0x26000/4]^=1;
        status=2; active=0; prefix=position+1;
    }
}
uint32_t rd(unsigned r) {
    switch(r) {
        case 0:return 0x424e5431; case 4:return 1; case 8:return 4095;
        case 12:return 100000000; case 0x18:return status&2 ? 128 : 0;
        case 0x504:return active; case 0x604:if(active) advance(); return status;
        case 0x608:return queued_token; case 0x60c:return position;
        case 0x610:return 40000000; case 0x618:return prefix;
        case 0x620:return (uint32_t)(BITNET_SCRATCH_BASE+0x44000);
        case 0x624:return (uint32_t)((BITNET_SCRATCH_BASE+0x44000)>>32);
        case 0x614:
            if(mode==2 && active && stages==1 && !fired && ++stage_reads==2) { advance(); fired=1; }
            return (stages<<8)|(stages<30 ? stages+1 : 31);
        default:return 0;
    }
}
void wr(unsigned r,uint32_t v) {
    if(r==0x14) irq_enable=v;
    else if(r==0x608) queued_token=v;
    else if(r==0x60c) position=v&8191;
    else if(r==0x628) { require(!active,"ACK while active"); status=0; }
    else if(r==0x600) {
        require(!active && irq_enable==128,"bad command ownership/IRQ");
        if(v&2) { status=2; prefix=0; stages=0; }
        else if(queued_token>=128256 || position>=4096) status=10;
        else if(position!=prefix) status=18;
        else {
            require(position<5 && queued_token==token[position],"wrong token transported");
            for(unsigned i=0;i<1280;i++) require(scratch[0x40000/4+i]==0xa55a1234,"PS preloaded embedding");
            memcpy(scratch+0x40000/4,fixture[position],5120);
            active=1; status=1; stages=0;
        }
    }
}
void open_control(void) {
    mode=atoi(getenv("DECODER_PEER_MODE"));
    for(unsigned p=0;p<5;p++) {
        char path[4096]; snprintf(path,sizeof path,"%s/token%u.bin",getenv("DECODER_PEER_FIXTURES"),p);
        FILE *f=fopen(path,"rb"); require(f!=NULL,"fixture open");
        uint32_t h[8]; require(fread(h,4,8,f)==8,"header read"); token[p]=h[2];
        require(fread(fixture[p],4,60160,f)==60160,"fixture read"); fclose(f);
    }
}
void close_control(void) { require(compares==2 && !active && !irq_enable,"cleanup/model verification missing"); }
void check_model_file(FILE *f) { (void)f; }
double compare_model(FILE *f,volatile uint32_t *m,int pending) {
    (void)f; (void)m; (void)pending; require(!active,"model compare while active"); compares++; return 1;
}
volatile uint32_t *map_reserved_region(uint64_t offset,uint64_t size,int writable) {
    (void)writable;
    if(offset==BITNET_MODEL_KV_OFFSET) { cache=calloc(1,size); require(cache!=NULL,"cache allocation"); return cache; }
    require(offset==0,"unknown region"); return calloc(1,4);
}
void unmap_reserved_region(volatile uint32_t *p,uint64_t size) { (void)size; free((void *)p); }
volatile uint32_t *map_reserved_scratch(void) { scratch=calloc(1,0x1000000); require(scratch!=NULL,"scratch allocation"); return scratch; }
void unmap_reserved_scratch(volatile uint32_t *p) { free((void *)p); }
