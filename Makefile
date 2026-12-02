NAME=fastmem
ASM=nasm
AR=ar
CC=gcc
NFLAGS=-f elf64
CFLAGS=-O2 -fno-pie -Iinclude

ASRC=$(wildcard src/*.asm)
CSRC=$(wildcard src/*.c)
AOBJ=$(patsubst src/%.asm,build/%.o,$(ASRC))
COBJ=$(patsubst src/%.c,build/%.o,$(CSRC))
OBJ=$(AOBJ) $(COBJ)

all: build/lib$(NAME).a

build:
	mkdir -p build

build/%.o: src/%.asm | build
	$(ASM) $(NFLAGS) $< -o $@

build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c $< -o $@

build/lib$(NAME).a: $(OBJ)
	$(AR) rcs $@ $^

clean:
	rm -rf build
