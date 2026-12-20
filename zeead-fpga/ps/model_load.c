#define _POSIX_C_SOURCE 200809L
#include <inttypes.h>
#include <stdlib.h>
#include <string.h>
#include "board_config.h"
#include "model_config.h"
#include "model_memory.h"
#include "reserved_memory.h"
#include "uio_control.h"

int main(int argc,char **argv) {
    if ((argc!=4 && argc!=5) || (strcmp(argv[1],"load") && strcmp(argv[1],"verify") && strcmp(argv[1],"probe"))) {
        fprintf(stderr,"Usage: %s load|verify|probe model.bin results.json [resident-marker.bin]\n",argv[0]); return EXIT_FAILURE;
    }
    int loading=!strcmp(argv[1],"load");
    int probing=!strcmp(argv[1],"probe");
    require(!probing || argc==5,"Probe requires a resident identity marker");
    uint32_t marker[1024]={0};
    if (argc==5) {
        FILE *identity=fopen(argv[4],"rb");
        if (!identity) fail("open resident identity");
        require(fread(marker,1,sizeof marker,identity)==sizeof marker && fgetc(identity)==EOF,
                "Resident identity must be exactly 4096 bytes");
        fclose(identity);
    }
    FILE *file=fopen(argv[2],"rb");
    if (!file) fail("open model image");
    check_model_file(file);
    open_control();
    require(rd(0)==0x424e5431 && rd(4)==1 && (rd(8)&12)==12,"Matrix/DDR firmware missing");
    require(!(rd(0x204)&1) && !(rd(0x104)&1) && !(rd(0x304)&1) &&
            (!(rd(8)&512) || !(rd(0x404)&1)),
            "DDR engine active; reload firmware before model loading");
    require(BITNET_MODEL_BYTES<=BITNET_MODEL_KV_OFFSET && BITNET_MODEL_BYTES<=BITNET_SCRATCH_BASE-BITNET_DDR_BASE,
            "Model overlaps mutable DDR regions");
    // The final reserved page is outside model, KV and scratch. It stores only
    // fast-start identity, never model data; changing the layout must preserve this gap.
    uint64_t marker_offset=BITNET_DDR_LIMIT-BITNET_DDR_BASE-4096;
    require(BITNET_SCRATCH_BASE-BITNET_DDR_BASE+BITNET_SCRATCH_BYTES<=marker_offset,
            "Resident marker overlaps scratch");
    volatile uint32_t *identity=map_reserved_region(marker_offset,4096,!probing);
    volatile uint32_t *memory=map_reserved_region(0,probing ? 4096 : BITNET_MODEL_BYTES,loading);
    if (probing) {
        uint32_t header[1024];
        rewind(file);
        require(fread(header,1,sizeof header,file)==sizeof header,"Read model header");
        barrier();
        for (unsigned i=0;i<1024;i++) {
            require(identity[i]==marker[i],"Resident identity mismatch; full reload required");
            require(memory[i]==header[i],"Resident header mismatch; full reload required");
        }
    } else {
        identity[0]=0; barrier(); // Invalidate before any load or full validation.
    }
    double write_seconds=loading ? write_model(file,memory) : 0;
    double verify_seconds=probing ? 0 : compare_model(file,memory,loading);
    if (loading) publish_model(file,memory);
    if (!probing && argc==5) {
        for (unsigned i=1;i<1024;i++) identity[i]=marker[i];
        barrier(); identity[0]=marker[0]; barrier();
        for (unsigned i=0;i<1024;i++) require(identity[i]==marker[i],"Resident marker write failed");
    }
    unmap_reserved_region(identity,4096);
    unmap_reserved_region(memory,probing ? 4096 : BITNET_MODEL_BYTES);
    fclose(file); close_control();
    FILE *results=fopen(argv[3],"w");
    if (!results) fail("open model load results");
    fprintf(results,"{\"operation\":\"%s\",\"ddr_base\":%" PRIu64 ",\"model_bytes\":%" PRIu64
            ",\"verified_bytes\":%" PRIu64 ",\"write_seconds\":%.9f,\"verify_seconds\":%.9f,\"passed\":true}\n",
            argv[1],BITNET_DDR_BASE,BITNET_MODEL_BYTES,probing ? UINT64_C(0) : BITNET_MODEL_BYTES,write_seconds,verify_seconds);
    if (fclose(results)) fail("write model load results");
    printf("PASS: %s resident model, %" PRIu64 " bytes; write %.3f s, readback %.3f s\n",
           argv[1],BITNET_MODEL_BYTES,write_seconds,verify_seconds);
    return EXIT_SUCCESS;
}
