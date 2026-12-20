// Physical-board control/IRQ/arithmetic verification. This is a bring-up test,
// not an inference implementation. MMIO accesses must be aligned uint32 loads
// and stores: byte-wise reads would break read-to-pop result semantics.
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <inttypes.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

enum { ID=0, ABI=4, CAP=8, CLOCK_HZ=12, SCRATCH=16, IRQ_ENABLE=20,
       IRQ_STATUS=24, IRQ_TRIGGER=28, TICKS=32, ACTIVATIONS=64, WEIGHTS=80,
       SUBMIT=84, DOT_STATUS=88, DOT_RESULT=92 };
#include "uio_control.h"

static uint32_t hexword(const char *data) {
    char text[9];
    memcpy(text, data, 8);
    text[8] = 0;
    char *end;
    unsigned long result = strtoul(text, &end, 16);
    require(end == text + 8, "Malformed vector word");
    return (uint32_t)result;
}
static void vectors(const char *beat_file, const char *expected_file) {
    FILE *beats = fopen(beat_file, "r"), *expected = fopen(expected_file, "r");
    if (!beats || !expected) fail("open vector files");
    char line[128], answer[128];
    unsigned nbeats = 0, packets = 0;
    wr(IRQ_ENABLE, 2);
    double start = now();
    while (fgets(line, sizeof line, beats)) {
        require(strcspn(line, "\r\n") == 41 && (line[0] == '0' || line[0] == '1'), "Malformed beat");
        uint32_t last = (uint32_t)(line[0] - '0');
        double deadline = now() + 2;
        while (!(rd(DOT_STATUS) & 1)) require(now() < deadline, "Dot input blocked");
        for (unsigned word = 0; word < 4; word++)
            wr(ACTIVATIONS + 4*word, hexword(line + 9 + (3-word)*8));
        wr(WEIGHTS, hexword(line + 1));
        if (last) enable_irq();
        wr(SUBMIT, 1 | (last << 1));
        nbeats++;
        if (last) {
            (void)wait_irq();
            require(fgets(answer, sizeof answer, expected) != NULL && strcspn(answer, "\r\n") == 9,
                    "Missing expected result");
            require(answer[0] == '0' || answer[0] == '1', "Malformed expected error flag");
            uint32_t status = rd(DOT_STATUS);
            require((status & 2) && ((status >> 2) & 1) == (uint32_t)(answer[0]-'0'), "Dot status/error mismatch");
            uint32_t result = rd(DOT_RESULT);
            if (result != hexword(answer + 1)) {
                fprintf(stderr, "Packet %u got %08" PRIx32 " expected %.8s\n", packets, result, answer+1);
                fail("Numerical mismatch");
            }
            require(!(rd(IRQ_STATUS) & 2), "Result consumption did not clear interrupt source");
            packets++;
        }
    }
    require(nbeats && packets && line[0] == '1' && !fgets(answer, sizeof answer, expected), "Vector stream incomplete");
    require(!ferror(beats) && !ferror(expected), "Vector read failure");
    fclose(beats);
    fclose(expected);
    wr(IRQ_ENABLE, 0);
    printf("PASS: %u packets / %u beats match scalar reference on physical PL (%.6f s via MMIO)\n",
           packets, nbeats, now()-start);
}
int main(int argc, char **argv) {
    if (argc != 1 && argc != 3) {
        fprintf(stderr, "Usage: %s [dot_beats.hex dot_expected.hex]\n", argv[0]);
        return EXIT_FAILURE;
    }
    open_control();
    uint32_t identity = rd(ID), abi = rd(ABI), capabilities = rd(CAP);
    printf("Firmware ID=%08" PRIx32 " ABI=%" PRIu32 " capabilities=%08" PRIx32 "\n", identity, abi, capabilities);
    require(identity == 0x424e5431 && abi == 1 && (capabilities & 3) == 3, "Wrong control firmware/ABI");
    wr(IRQ_ENABLE, 0);
    wr(IRQ_STATUS, 1);
    require(!(rd(DOT_STATUS) & 2), "Pending result at startup; reload firmware before testing");
    for (uint32_t i = 0; i < 1024; i++) {
        uint32_t value = (i * UINT32_C(0x9e3779b9)) ^ UINT32_C(0xa55a1234);
        wr(SCRATCH, value);
        require(rd(SCRATCH) == value, "MMIO scratch mismatch");
    }
    uint32_t tick_start = rd(TICKS);
    double start = now();
    struct timespec delay = {.tv_sec=0, .tv_nsec=100000000};
    while (nanosleep(&delay, &delay) && errno == EINTR) {}
    uint32_t tick_end = rd(TICKS);
    double seconds = now() - start;
    double hz = (uint32_t)(tick_end - tick_start) / seconds;
    double nominal = rd(CLOCK_HZ);
    require(hz > nominal * .98 && hz < nominal * 1.02, "PL clock differs from firmware contract");
    wr(IRQ_ENABLE, 1);
    enable_irq();
    wr(IRQ_TRIGGER, 1);
    uint32_t count = wait_irq();
    require(rd(IRQ_STATUS) & 1, "IRQ source missing");
    wr(IRQ_STATUS, 1);
    require(!(rd(IRQ_STATUS) & 1), "IRQ W1C failed");
    wr(IRQ_ENABLE, 0);
    printf("PASS: 1024 MMIO round trips, PL clock %.3f MHz, UIO IRQ count %" PRIu32 "\n", hz/1e6, count);
    if (argc == 3) vectors(argv[1], argv[2]);
    close_control();
    return EXIT_SUCCESS;
}
