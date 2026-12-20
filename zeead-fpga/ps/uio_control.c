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

#include "uio_control.h"
#include "model_config.h"
static volatile uint32_t *registers;
static int device_fd;

void fail(const char *message) {
    fprintf(stderr, "FAIL: %s (errno=%d: %s)\n", message, errno, strerror(errno));
    exit(EXIT_FAILURE);
}
void require(int condition, const char *message) {
    if (!condition) { errno = 0; fail(message); }
}
void barrier(void) {
#if defined(__aarch64__)
    __asm__ volatile("dmb sy" ::: "memory");
#else
    __sync_synchronize();
#endif
}
uint32_t rd(unsigned offset) {
    barrier();
    uint32_t result = registers[offset / 4];
    barrier();
    return result;
}
void wr(unsigned offset, uint32_t value) {
    barrier();
    registers[offset / 4] = value;
    barrier();
}
double now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) fail("clock_gettime");
    return (double)t.tv_sec + (double)t.tv_nsec * 1e-9;
}
static uint64_t read_number(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) fail(path);
    char data[80];
    if (!fgets(data, sizeof data, f)) fail("read sysfs number");
    fclose(f);
    return strtoull(data, NULL, 0);
}
static void open_control_impl(int generation_owner) {
    glob_t matches;
    require(glob("/sys/class/uio/uio*/name", 0, NULL, &matches) == 0, "No UIO devices found");
    char sysfs[512] = {0};
    for (size_t i = 0; i < matches.gl_pathc; i++) {
        FILE *f = fopen(matches.gl_pathv[i], "r");
        if (!f) continue;
        char name[80] = {0};
        if (fgets(name, sizeof name, f) && !strcmp(name, "bitnet-control\n")) {
            require(!sysfs[0], "Multiple bitnet-control devices found");
            snprintf(sysfs, sizeof sysfs, "%s", matches.gl_pathv[i]);
            *strrchr(sysfs, '/') = 0;
        }
        fclose(f);
    }
    globfree(&matches);
    require(sysfs[0], "bitnet-control UIO device not found");
    char path[600];
    snprintf(path, sizeof path, "%s/maps/map0/addr", sysfs);
    uint64_t address = read_number(path);
    snprintf(path, sizeof path, "%s/maps/map0/size", sysfs);
    uint64_t size = read_number(path);
    snprintf(path, sizeof path, "%s/maps/map0/offset", sysfs);
    require(read_number(path) == 0 && size >= 4096 && size <= 65536, "Unexpected UIO aperture");
    snprintf(path, sizeof path, "/dev/%s", strrchr(sysfs, '/') + 1);
    device_fd = open(path, O_RDWR | O_CLOEXEC);
    if (device_fd < 0) fail("open UIO");
    if (flock(device_fd, LOCK_EX | LOCK_NB)) fail("UIO device is already in use");
    registers = mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE, MAP_SHARED, device_fd, 0);
    if (registers == MAP_FAILED) fail("mmap UIO");
    if (rd(0)==0x424e5431) {
        require(rd(0x24)==BITNET_MODEL_ABI,"Firmware/model packing ABI mismatch; load matching firmware");
        uint32_t capabilities = rd(8);
        if (capabilities & 8192)
            require(!(rd(0x804)&(generation_owner ? 1 : 0x101)), "Generation owns active or retained context; clear it through its owner before using diagnostic clients");
        if (capabilities & 1024)
            require(!(rd(0x504)&1), "Layer command is still active; wait for completion or reload firmware");
        if (capabilities & 4096)
            require(!(rd(0x704)&1), "LM-head command is still active; wait for completion or reload firmware");
    }
    fprintf(generation_owner ? stderr : stdout,"Mapped %s: address=0x%" PRIx64 " size=%" PRIu64 "\n", path, address, size);
}
void open_control(void) { open_control_impl(0); }
void open_generation_control(void) { open_control_impl(1); }
void enable_irq(void) {
    uint32_t enable = 1;
    if (write(device_fd, &enable, sizeof enable) != sizeof enable) fail("enable UIO IRQ");
}
uint32_t wait_irq(void) {
    return wait_irq_timeout(2000);
}
uint32_t wait_irq_timeout(int timeout_ms) {
    require(timeout_ms>0, "Invalid UIO interrupt timeout");
    struct pollfd descriptor = {.fd=device_fd, .events=POLLIN};
    int result;
    do result = poll(&descriptor, 1, timeout_ms); while (result < 0 && errno == EINTR);
    require(result == 1 && (descriptor.revents & POLLIN), "UIO interrupt timeout/error");
    uint32_t count;
    if (read(device_fd, &count, sizeof count) != sizeof count) fail("read UIO IRQ");
    return count;
}

void close_control(void) { close(device_fd); }
