CC ?= cc
CFLAGS ?= -O2 -std=c11 -Wall -Wextra -Werror

all: control_smoke ddr_bench port_bandwidth_bench matvec_bench vector_bench attention_bench layer_bench decoder_bench head_bench generation_bench token_transport model_load

control_smoke: control_smoke.c uio_control.c uio_control.h
	$(CC) $(CFLAGS) -o $@ control_smoke.c uio_control.c

ddr_bench: ddr_bench.c uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ ddr_bench.c uio_control.c reserved_memory.c

matvec_bench: matvec_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ matvec_bench.c model_memory.c uio_control.c reserved_memory.c

vector_bench: vector_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ vector_bench.c model_memory.c uio_control.c reserved_memory.c

model_load: model_load.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ model_load.c model_memory.c uio_control.c reserved_memory.c

clean:
	rm -f control_smoke ddr_bench port_bandwidth_bench matvec_bench vector_bench attention_bench layer_bench decoder_bench head_bench generation_bench token_transport model_load
	rm -f layer_probe layer_sequence_probe generation_backpressure

generation_backpressure: generation_backpressure.c uio_control.c uio_control.h
	$(CC) $(CFLAGS) -o $@ generation_backpressure.c uio_control.c

token_transport: token_transport.c uio_control.c uio_control.h
	$(CC) $(CFLAGS) -o $@ token_transport.c uio_control.c

generation_bench: generation_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ generation_bench.c model_memory.c uio_control.c reserved_memory.c

head_bench: head_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ head_bench.c model_memory.c uio_control.c reserved_memory.c

attention_bench: attention_bench.c uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ attention_bench.c uio_control.c reserved_memory.c

.PHONY: all clean

layer_bench: layer_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ layer_bench.c model_memory.c uio_control.c reserved_memory.c

decoder_bench: decoder_bench.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ decoder_bench.c model_memory.c uio_control.c reserved_memory.c

layer_probe: layer_probe.c model_memory.c model_memory.h model_config.h uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ layer_probe.c model_memory.c uio_control.c reserved_memory.c

port_bandwidth_bench: port_bandwidth_bench.c uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ port_bandwidth_bench.c uio_control.c reserved_memory.c

layer_sequence_probe: layer_sequence_probe.c uio_control.c uio_control.h board_config.h reserved_memory.c reserved_memory.h
	$(CC) $(CFLAGS) -o $@ layer_sequence_probe.c uio_control.c reserved_memory.c
