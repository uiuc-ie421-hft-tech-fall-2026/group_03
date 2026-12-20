// Host-only protocol tests. Does not emulate transformer arithmetic.
#include <stdio.h>
#include <stdlib.h>
#include "../ps/uio_control.h"
static unsigned appended,processed,limit,available,generated,sequence,done;
void fail(const char *message) { fprintf(stderr,"FAIL: %s\n",message);exit(1); }
void require(int condition,const char *message) { if(!condition) fail(message); }
void barrier(void) {}
void open_generation_control(void) {}
void close_control(void) { require(!appended,"Exit did not clear retained context"); }
void enable_irq(void) {}
double now(void) { static double ticks;return ticks+=0.1; }
uint32_t wait_irq_timeout(int timeout_ms) {
    const char *expected=getenv("MOCK_IRQ_TIMEOUT_MS");
    require(timeout_ms>0 && done,"Wait without a mock completion");
    if(expected && timeout_ms>10000)
        require(timeout_ms==atoi(expected),"Configured IRQ timeout was not passed to the generation wait");
    return 1;
}
uint32_t rd(unsigned offset) {
    if(getenv("MOCK_BANDWIDTH")) {
        if(offset==0x900) return 0x42575031;
        if(offset==0x904) return 777;
        if(offset==0x908) return 2;
        if(offset>=0x920 && offset<0x9a0 && (offset-0x920)%0x20<20)
            return 100*(1+(offset-0x920)/0x20)+(offset-0x920)%0x20/4;
    }
    if(offset>=0x900 && offset<0x9a0) fail("Unadvertised bandwidth register read");
    switch(offset) {
        case 0:return 0x424e5431;
        case 8:return getenv("MOCK_BANDWIDTH") ? 0xffff : 16383;
        case 12:return 100000000;
        case 0x720:return 22500000;
        case 0x804:return (appended ? 256:0)|(done ? 2:0)|(available ? 8:0);
        case 0x80c:require(available>0,"Empty output read");available--;return 1000+sequence++;
        case 0x814:return appended;
        case 0x818:case 0x830:return processed;
        case 0x820:return generated;
        case 0x824:return 100;
        case 0x828:return appended==4096 ? 3:2;
        default:return 0;
    }
}
void wr(unsigned offset,uint32_t value) {
    switch(offset) {
        case 0x808:require(!available && appended<4096 && value<128256,"Invalid append reached mock hardware");appended++;done=0;break;
        case 0x810:limit=value;break;
        case 0x82c:done=0;break;
        case 0x800:
            if(value==3) { appended=processed=available=generated=0;done=1; }
            else {
                require(value==1 && limit && !available && appended>processed && appended<4096,"Invalid generate reached mock hardware");
                available=generated=limit<4096-appended ? limit:4096-appended;
                appended+=generated;processed=appended-1;done=1;
            }
            break;
        default:break;
    }
}
