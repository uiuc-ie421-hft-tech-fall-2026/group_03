// Reserved-memory validation and aligned Device-memory mappings shared by PS apps.
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>
#include <string.h>
#include "board_config.h"
#include "uio_control.h"
#include "reserved_memory.h"
static uint64_t be64(const unsigned char *p) {
    uint64_t value=0;
    for (unsigned i=0;i<8;i++) value=(value<<8)|p[i];
    return value;
}
void verify_reservation(void) {
    FILE *f=fopen(BITNET_RESERVED_PATH "/reg", "rb");
    if (!f) fail("open live reservation");
    unsigned char reg[17];
    require(fread(reg,1,sizeof reg,f)==16, "Wrong reservation reg size");
    fclose(f);
    require(be64(reg)==BITNET_DDR_BASE && be64(reg+8)==BITNET_DDR_LIMIT-BITNET_DDR_BASE,
            "Live DDR reservation differs from compiled layout");
    require(access(BITNET_RESERVED_PATH "/no-map",F_OK)==0, "Reservation lacks no-map");
    f=fopen("/proc/iomem","r");
    if (!f) fail("open iomem");
    char line[512];
    int visible_ram=0;
    while (fgets(line,sizeof line,f)) {
        uint64_t begin,end;
        if (strstr(line,": System RAM") && sscanf(line," %" SCNx64 "-%" SCNx64,&begin,&end)==2) {
            if (end) visible_ram=1;
            require(end < BITNET_DDR_BASE || begin >= BITNET_DDR_LIMIT, "Reserved DDR overlaps System RAM");
        }
    }
    require(!ferror(f) && visible_ram, "Cannot verify unmasked System RAM ranges; run as root");
    fclose(f);
}

volatile uint32_t *map_reserved_region(uint64_t offset,uint64_t bytes,int writable) {
    verify_reservation();
    uint64_t size=BITNET_DDR_LIMIT-BITNET_DDR_BASE;
    require(bytes && !(offset%4096) && !(bytes%4096) && offset<size && bytes<=size-offset,
            "Invalid reserved-memory mapping bounds/alignment");
    int fd=open("/dev/mem",(writable ? O_RDWR : O_RDONLY)|O_SYNC|O_CLOEXEC);
    if (fd<0) fail("open reserved DDR");
    void *mapped=mmap(NULL,(size_t)bytes,PROT_READ|(writable ? PROT_WRITE : 0),MAP_SHARED,fd,
                      (off_t)(BITNET_DDR_BASE+offset));
    if (mapped==MAP_FAILED) fail("mmap reserved DDR");
    close(fd);
    return mapped;
}
void unmap_reserved_region(volatile uint32_t *mapped,uint64_t bytes) {
    if (munmap((void *)mapped,(size_t)bytes)) fail("munmap reserved DDR");
}
volatile uint32_t *map_reserved_scratch(void) {
    return map_reserved_region(BITNET_SCRATCH_BASE-BITNET_DDR_BASE,BITNET_SCRATCH_BYTES,1);
}
void unmap_reserved_scratch(volatile uint32_t *mapped) {
    unmap_reserved_region(mapped,BITNET_SCRATCH_BYTES);
}
