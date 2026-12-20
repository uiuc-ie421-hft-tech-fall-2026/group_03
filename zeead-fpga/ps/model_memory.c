// Copy and compare every model byte using aligned Device-memory accesses.
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <inttypes.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "model_config.h"
#include "model_memory.h"
#include "uio_control.h"

static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static uint64_t le64(const unsigned char *p) { return le32(p)|((uint64_t)le32(p+4)<<32); }
void check_model_file(FILE *file) {
    struct stat info;
    if (fstat(fileno(file),&info)) fail("stat model image");
    require(S_ISREG(info.st_mode) && (uint64_t)info.st_size==BITNET_MODEL_BYTES,"Wrong model image size/type");
    rewind(file);
    unsigned char page[4096];
    require(fread(page,1,sizeof page,file)==sizeof page,"Truncated model header");
    require(!memcmp(page,BITNET_MODEL_MAGIC,8) && le32(page+8)==BITNET_MODEL_ABI &&
            le32(page+12)==BITNET_MODEL_TENSOR_COUNT && le64(page+16)==BITNET_MODEL_BYTES &&
            le64(page+24)==BITNET_MODEL_KV_OFFSET && le64(page+32)==BITNET_MODEL_KV_BYTES,
            "Model header differs from compiled contract");
    for (unsigned i=40;i<sizeof page;i++) require(!page[i],"Nonzero model header padding");
    rewind(file);
}
double write_model(FILE *file,volatile uint32_t *memory) {
    check_model_file(file);
    double start=now();
    // Keep the magic invalid until the body has passed full readback.
    memory[0]=0; memory[1]=0; barrier();
    unsigned char buffer[65536];
    for (uint64_t offset=0;offset<BITNET_MODEL_BYTES;) {
        size_t count=BITNET_MODEL_BYTES-offset<sizeof buffer ? (size_t)(BITNET_MODEL_BYTES-offset) : sizeof buffer;
        require(fread(buffer,1,count,file)==count,"Model read failed during load; image remains invalid");
        for (size_t i=0;i<count;i+=4) if (offset+i>=8) memory[(offset+i)/4]=le32(buffer+i);
        offset+=count;
    }
    barrier();
    return now()-start;
}
double compare_model(FILE *file,volatile uint32_t *memory,int pending_header) {
    check_model_file(file);
    double start=now();
    unsigned char buffer[65536];
    barrier();
    for (uint64_t offset=0;offset<BITNET_MODEL_BYTES;) {
        size_t count=BITNET_MODEL_BYTES-offset<sizeof buffer ? (size_t)(BITNET_MODEL_BYTES-offset) : sizeof buffer;
        require(fread(buffer,1,count,file)==count,"Model read failed during comparison");
        for (size_t i=0;i<count;i+=4) {
            uint32_t expected=pending_header && offset+i<8 ? 0 : le32(buffer+i);
            uint32_t actual=memory[(offset+i)/4];
            if (actual!=expected) {
                fprintf(stderr,"Model DDR mismatch at offset 0x%" PRIx64 ": got %08x expected %08x\n",offset+i,actual,expected);
                fail("Resident model readback mismatch");
            }
        }
        offset+=count;
    }
    barrier();
    return now()-start;
}
void publish_model(FILE *file,volatile uint32_t *memory) {
    unsigned char magic[8];
    rewind(file); require(fread(magic,1,sizeof magic,file)==sizeof magic,"Read model magic");
    memory[1]=le32(magic+4); barrier(); memory[0]=le32(magic); barrier();
    require(memory[0]==le32(magic) && memory[1]==le32(magic+4),"Model magic readback mismatch");
}
