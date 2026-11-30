# Builds the C modules of CRTS into ../bin
CC      = gcc
CFLAGS  = -Wall -Wextra -O2
BIN     = ../bin
TARGETS = $(BIN)/shm_stats $(BIN)/sock_server $(BIN)/sock_client

all: $(TARGETS)

$(BIN)/%: %.c
	@mkdir -p $(BIN)
	$(CC) $(CFLAGS) -o $@ $<

clean:
	rm -f $(TARGETS)

.PHONY: all clean
