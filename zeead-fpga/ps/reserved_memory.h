#pragma once
#include <stdint.h>
void verify_reservation(void);
volatile uint32_t *map_reserved_region(uint64_t offset,uint64_t bytes,int writable);
void unmap_reserved_region(volatile uint32_t *mapped,uint64_t bytes);
volatile uint32_t *map_reserved_scratch(void);
void unmap_reserved_scratch(volatile uint32_t *mapped);
