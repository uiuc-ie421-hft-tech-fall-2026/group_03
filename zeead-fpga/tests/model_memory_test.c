// Exercise the real loader copy/readback implementation against host memory.
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
#include "model_config.h"
#include "model_memory.h"
#include "uio_control.h"

static void rejected(FILE *file,volatile uint32_t *memory,int pending) {
    pid_t child=fork();
    if (child<0) fail("fork negative loader test");
    if (!child) { compare_model(file,memory,pending); _exit(0); }
    int status;
    require(waitpid(child,&status,0)==child && WIFEXITED(status) && WEXITSTATUS(status)!=0,
            "Corrupted model was accepted");
}
int main(int argc,char **argv) {
    require(argc==2,"Usage: model_memory_test build/model/model.bin");
    FILE *file=fopen(argv[1],"rb"); if (!file) fail("open test image");
    volatile uint32_t *memory=calloc(1,BITNET_MODEL_BYTES);
    if (!memory) fail("allocate model test memory");
    write_model(file,memory);
    require(!memory[0] && !memory[1],"Model magic published before readback");
    compare_model(file,memory,1);
    memory[BITNET_MODEL_BYTES/4-1]^=1;
    rejected(file,memory,1);
    memory[BITNET_MODEL_BYTES/4-1]^=1;
    publish_model(file,memory);
    compare_model(file,memory,0);
    memory[65536/4]^=1;
    rejected(file,memory,0);
    memory[65536/4]^=1;
    memory[0]=0;
    rejected(file,memory,0);
    FILE *bad=tmpfile(); if (!bad) fail("create invalid header test");
    require(!ftruncate(fileno(bad),(off_t)BITNET_MODEL_BYTES),"size invalid header test");
    rejected(bad,memory,0);
    fclose(bad); fclose(file); free((void *)memory);
    puts("PASS: full model copy/readback, deferred header, last-word/chunk corruption and invalid headers");
    return 0;
}
