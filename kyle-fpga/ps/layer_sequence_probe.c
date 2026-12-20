// Diagnostic only: PS supplies reference layer inputs; PL performs every layer operation.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "reserved_memory.h"
#include "uio_control.h"
static unsigned le32(const unsigned char *p) { return (unsigned)p[0]|(unsigned)p[1]<<8|(unsigned)p[2]<<16|(unsigned)p[3]<<24; }
static void address(unsigned r,uint64_t a) { wr(r,(unsigned)a);wr(r+4,(unsigned)(a>>32)); }
static void clear(void) {
    wr(0x14,128);wr(0x628,1);enable_irq();wr(0x600,3);(void)wait_irq();
    require(rd(0x604)==2 && !rd(0x618),"Decoder clear failed");wr(0x628,1);
}
int main(int argc,char **argv) {
    if(argc!=4) { fprintf(stderr,"Usage: layer_sequence_probe input.bin capture.bin results.json\n");return 1; }
    FILE *f=fopen(argv[1],"rb");require(f!=NULL,"open input");
    unsigned char h[32];require(fread(h,1,32,f)==32 && !memcmp(h,"BNTLSEQ1",8),"Input header");
    unsigned layer=le32(h+8),count=le32(h+12);
    require(layer<30 && count>0 && count<=4096 && le32(h+16)==2560 && !le32(h+20) && !le32(h+24) && !le32(h+28),"Invalid sequence descriptor");
    size_t bytes=(size_t)count*5120;unsigned char *input=malloc(bytes);require(input!=NULL,"allocate inputs");
    require(fread(input,1,bytes,f)==bytes && fgetc(f)==EOF,"Input length");fclose(f);
    FILE *capture=fopen(argv[2],"wb"),*result=fopen(argv[3],"w");require(capture && result,"open outputs");
    open_control();require(rd(8)&2048,"Decoder firmware required");
    volatile uint32_t *scratch=map_reserved_scratch();clear();
    fprintf(result,"{\"layer\":%u,\"positions\":%u,\"records\":[",layer,count);
    unsigned failed=0;uint32_t *buffer=malloc(0x26000+5120);require(buffer!=NULL,"allocate capture");
    for(unsigned pos=0;pos<count;pos++) {
        for(unsigned i=0;i<1280;i++) scratch[0x40000/4+i]=le32(input+(size_t)pos*5120+i*4);
        barrier();address(0x508,BITNET_SCRATCH_BASE+0x40000);address(0x510,BITNET_SCRATCH_BASE+0x42000);address(0x518,BITNET_SCRATCH_BASE);
        wr(0x520,layer);wr(0x524,pos);wr(0x14,64);wr(0x538,1);enable_irq();wr(0x500,1);(void)wait_irq();
        unsigned status=rd(0x504),stages=rd(0x52c),detail=rd(0x530),attention=rd(0x534);
        require(!(status&1),"Layer still active");
        unsigned ok=status==2 && ((stages>>8)&31)==18 && !detail && !attention;
        fprintf(result,"%s{\"position\":%u,\"status\":%u,\"cycles\":%u,\"stages\":%u,\"detail\":%u,\"attention\":%u}",pos?",":"",pos,status,rd(0x528),stages,detail,attention);
        for(unsigned i=0;i<0x26000/4;i++) buffer[i]=scratch[i];
        for(unsigned i=0;i<1280;i++) buffer[0x26000/4+i]=scratch[0x42000/4+i];
        require(fwrite(buffer,1,0x26000+5120,capture)==0x26000+5120,"write capture");
        wr(0x538,1);if(!ok) { failed=1;break; }
    }
    clear();wr(0x14,0);unmap_reserved_scratch(scratch);close_control();free(input);free(buffer);
    fprintf(result,"],\"execution_passed\":%s}\n",failed?"false":"true");
    require(!fclose(capture) && !fclose(result),"close outputs");return failed?1:0;
}
