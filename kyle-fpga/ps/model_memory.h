#pragma once
#include <stdint.h>
#include <stdio.h>
// Caller owns the UIO lock, validates the live reservation and maps model DDR.
// The host/board Python wrapper validates manifest provenance and SHA-256.
void check_model_file(FILE *file);
double write_model(FILE *file,volatile uint32_t *memory);
double compare_model(FILE *file,volatile uint32_t *memory,int pending_header);
void publish_model(FILE *file,volatile uint32_t *memory);
