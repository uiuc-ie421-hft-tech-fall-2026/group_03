// Capture one position-zero resident layer, including retained intermediates.
// PS transports an independently verified input; all layer arithmetic is in PL.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void address(unsigned r,uint64_t a) { wr(r,(uint32_t)a); wr(r+4,(uint32_t)(a>>32)); }
static void clear(void) {
    wr(0x14,128); wr(0x628,1); enable_irq(); wr(0x600,3); (void)wait_irq();
    require(rd(0x604)==2 && !rd(0x618),"Decoder clear failed"); wr(0x628,1);
}
int main(int argc,char **argv) {
    if(argc!=5) { fprintf(stderr,"Usage: %s results.json model.bin input.bin capture.bin\n",argv[0]); return 1; }
    unsigned char input[5152];
    FILE *f=fopen(argv[3],"rb"); if(!f) fail("open probe input");
    require(fread(input,1,sizeof input,f)==sizeof input && fgetc(f)==EOF,"Probe input length"); fclose(f);
    unsigned layer=le32(input+8);
    require(!memcmp(input,"BNTLPR1\0",8) && layer<30 && !le32(input+12) && le32(input+16)==2560 &&
            !le32(input+20) && !le32(input+24) && !le32(input+28),"Probe input descriptor");
    FILE *model=fopen(argv[2],"rb"); if(!model) fail("open probe model");
    check_model_file(model); open_control(); require((rd(8)&2048)!=0,"Decoder firmware required");
    volatile uint32_t *resident=map_reserved_region(0,BITNET_MODEL_BYTES,0);
    double before=compare_model(model,resident,0);
    volatile uint32_t *scratch=map_reserved_scratch();
    clear();
    for(unsigned i=0;i<0x44000/4;i++) scratch[i]=0xa55a1234;
    for(unsigned i=0;i<1280;i++) scratch[0x40000/4+i]=le32(input+32+i*4);
    barrier(); address(0x508,BITNET_SCRATCH_BASE+0x40000);
    address(0x510,BITNET_SCRATCH_BASE+0x42000); address(0x518,BITNET_SCRATCH_BASE);
    wr(0x520,layer); wr(0x524,0); wr(0x14,64); wr(0x538,1); enable_irq();
    wr(0x500,1); (void)wait_irq();
    unsigned status=rd(0x504),cycles=rd(0x528),stages=rd(0x52c),detail=rd(0x530),attention=rd(0x534);
    require(!(status&1),"Probe still executing");
    uint32_t *capture=malloc(0x26000+5120); require(capture!=NULL,"allocate probe capture");
    for(unsigned i=0;i<0x26000/4;i++) capture[i]=scratch[i];
    for(unsigned i=0;i<1280;i++) capture[0x26000/4+i]=scratch[0x42000/4+i];
    f=fopen(argv[4],"wb"); if(!f) fail("open probe capture");
    require(fwrite(capture,1,0x26000+5120,f)==0x26000+5120,"write probe capture"); fclose(f); free(capture);
    wr(0x538,1); clear(); wr(0x14,0);
    double after=compare_model(model,resident,0);
    f=fopen(argv[1],"w"); if(!f) fail("open probe result");
    int ok=status==2 && ((stages>>8)&31)==18 && !detail && !attention;
    fprintf(f,"{\"layer\":%u,\"position\":0,\"status\":%u,\"cycles\":%u,\"stages\":%u,"
            "\"detail\":%u,\"attention\":%u,\"model_before_seconds\":%.6f,\"model_after_seconds\":%.6f,"
            "\"model_verified_bytes\":%llu,\"execution_passed\":%s}\n",layer,status,cycles,stages,detail,attention,
            before,after,(unsigned long long)BITNET_MODEL_BYTES,ok ? "true" : "false");
    fclose(f); fclose(model); unmap_reserved_region(resident,BITNET_MODEL_BYTES);
    unmap_reserved_scratch(scratch); close_control();
    return ok ? 0 : 1;
}
