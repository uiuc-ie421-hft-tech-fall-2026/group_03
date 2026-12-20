// Independent CPU/PL reserved-DDR pattern checks and PL cycle measurements.
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "board_config.h"
#include "uio_control.h"
#include "reserved_memory.h"

enum { IRQ_ENABLE=0x14, IRQ_STATUS=0x18, CMD=0x100, STATUS=0x104,
       ADDR_LO=0x108, ADDR_HI=0x10c, BYTES=0x110, SEED=0x114,
       CYCLES=0x118, BEATS=0x11c, ADDRESS_STALLS=0x120, DATA_STALLS=0x124,
       MEMORY_WAIT=0x128, MISMATCHES=0x12c, ACK=0x130, CHECKSUM=0x134 };
static volatile uint32_t *scratch;
static FILE *results;
static int record_count;

static void command(unsigned op, uint64_t address, uint32_t bytes, uint32_t seed,
                    unsigned errors, uint32_t expected_beats, const char *label) {
    require(!(rd(STATUS)&1), "DDR engine is busy; reload firmware after an abandoned command");
    wr(ACK,1);
    wr(ADDR_LO,(uint32_t)address); wr(ADDR_HI,(uint32_t)(address>>32));
    wr(BYTES,bytes); wr(SEED,seed);
    enable_irq();
    double start=now();
    wr(CMD,op);
    (void)wait_irq();
    double elapsed=now()-start;
    uint32_t status=rd(STATUS), cycles=rd(CYCLES), beats=rd(BEATS);
    if (status != (2|(errors<<2))) {
        fprintf(stderr,"%s: DDR status=%08" PRIx32 " expected=%08x\n",label,status,2|(errors<<2));
        fail("DDR command status mismatch");
    }
    require(beats==expected_beats && (rd(IRQ_STATUS)&4), "Wrong DDR beat count/IRQ source");
    if (expected_beats) require(cycles>=beats, "Invalid DDR cycle count");
    uint32_t as=rd(ADDRESS_STALLS), ds=rd(DATA_STALLS), mw=rd(MEMORY_WAIT);
    double mbps=cycles ? (double)beats*16*rd(12)/cycles/1e6 : 0;
    printf("%s: %u bytes, %u cycles, %.2f MB/s, stalls addr/data/wait=%u/%u/%u\n",
           label,bytes,cycles,mbps,as,ds,mw);
    fprintf(results,"%s{\"test\":\"%s\",\"op\":%u,\"address\":%" PRIu64
            ",\"bytes\":%u,\"cycles\":%u,\"beats\":%u,\"MBps\":%.6f,"
            "\"address_stalls\":%u,\"data_stalls\":%u,\"memory_wait\":%u,"
            "\"errors\":%u,\"mismatches\":%u,\"host_seconds\":%.9f}",
            record_count++ ? ",\n" : "",label,op,address,bytes,cycles,beats,mbps,as,ds,mw,
            errors,rd(MISMATCHES),elapsed);
    wr(ACK,1);
    require(!(rd(IRQ_STATUS)&4), "DDR IRQ acknowledgement failed");
}
static void pattern_test(uint32_t bytes, uint32_t seed) {
    // Start one beat before a page boundary; both canaries remain in scratch.
    const uint32_t offset=4096-16;
    uint64_t address=BITNET_SCRATCH_BASE+offset;
    volatile uint32_t *words=scratch+offset/4;
    require(offset+bytes+16<=BITNET_SCRATCH_BYTES, "Benchmark exceeds scratch");
    for (unsigned i=0;i<4;i++) { words[(int)i-4]=0xa55a1234; words[bytes/4+i]=0x1234a55a; }
    for (uint32_t i=0;i<bytes/4;i++) words[i]=seed+i;
    barrier();
    command(1,address,bytes,seed,0,bytes/16,"cpu_write_pl_check");
    command(2,address,bytes,~seed,0,bytes/16,"pl_write_cpu_check");
    barrier();
    uint32_t checksum=0;
    for (uint32_t i=0;i<bytes/4;i++) {
        uint32_t value=words[i];
        if (value != (~seed)+i) {
            fprintf(stderr,"CPU check word %u: got %08x expected %08x\n",i,value,(~seed)+i);
            fail("PL write differed from independent CPU pattern");
        }
        checksum ^= value;
    }
    for (unsigned i=0;i<4;i++) require(words[(int)i-4]==0xa55a1234 && words[bytes/4+i]==0x1234a55a,
                                      "PL write damaged canary");
    command(3,address,bytes,0,0,bytes/16,"pl_read_checksum");
    require(rd(CHECKSUM)==checksum, "PL checksum differs from independent CPU read");
    words[0]^=1;
    barrier();
    command(1,address,bytes,~seed,4,bytes/16,"detect_corruption");
    require(rd(MISMATCHES)==1, "Corrupted beat was not counted exactly once");
}
int main(int argc,char **argv) {
    if (argc!=2) { fprintf(stderr,"Usage: %s results.json\n",argv[0]); return EXIT_FAILURE; }
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&4), "DDR firmware missing/wrong ABI");
    require(!(rd(STATUS)&1), "DDR command still active; reload firmware before testing");
    if (rd(8)&8) require(!(rd(0x204)&1), "Matrix engine is still active; reload firmware before testing");
    if (rd(8)&128) require(!(rd(0x304)&1), "Vector engine is still active; reload firmware before testing");
    if (rd(8)&512) require(!(rd(0x404)&1), "Attention engine is still active; reload firmware before testing");
    scratch=map_reserved_scratch();
    results=fopen(argv[1],"w");
    if (!results) fail("open results file");
    fprintf(results,"{\"clock_hz\":%u,\"burst_beats\":%u,\"outstanding\":%u,\"records\":[\n",
            rd(12),rd(0x138)>>16,rd(0x138)&65535);
    wr(IRQ_ENABLE,4);
    const uint32_t sizes[]={16,32,65536,1048576,(uint32_t)BITNET_SCRATCH_BYTES-8192};
    for (unsigned i=0;i<sizeof sizes/sizeof *sizes;i++) pattern_test(sizes[i],0xffffffe0+i*123);
    command(2,BITNET_DDR_BASE-16,16,0,1,0,"reject_below_reservation");
    command(2,BITNET_DDR_LIMIT-16,32,0,1,0,"reject_cross_reservation");
    command(2,BITNET_SCRATCH_BASE+1,16,0,1,0,"reject_unaligned");
    command(2,BITNET_SCRATCH_BASE,0,0,1,0,"reject_empty");
    wr(IRQ_ENABLE,0);
    fprintf(results,"\n],\"passed\":true}\n");
    if (fclose(results)) fail("write results file");
    unmap_reserved_scratch(scratch);
    close_control();
    printf("PASS: %d DDR commands, independent CPU/PL data checks and canaries\n",record_count);
    return EXIT_SUCCESS;
}
