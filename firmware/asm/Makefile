# Toolchain RISC-V (auto-detecta riscv64-unknown-elf o riscv64-elf o riscv32-unknown-elf)
CROSS   ?= $(shell which riscv64-unknown-elf-gcc >/dev/null 2>&1 && echo riscv64-unknown-elf || \
             (which riscv64-elf-gcc >/dev/null 2>&1 && echo riscv64-elf || echo riscv32-unknown-elf))

CC      = $(CROSS)-gcc
AS      = $(CROSS)-as
LD      = $(CROSS)-ld
OBJCOPY = $(CROSS)-objcopy
OBJDUMP = $(CROSS)-objdump

AFLAGS  = -march=rv32i -mabi=ilp32
LDFLAGS = -T bram.ld -m elf32lriscv -nostdlib -N

# Subrutinas compartidas + programa principal (puedes cambiar APP desde consola: make APP=blink)
APP     ?= calculator
LIBS     = bin_to_bcd.o mult.o div.o wait.o putchar.o getchar.o
OBJECTS  = $(APP).o $(LIBS)

.PHONY: all clean flash run

all: $(APP).bin $(APP).lst

$(APP).bin: $(APP).elf
	$(OBJCOPY) -O binary $< $@
	chmod -x $@

$(APP).elf: $(OBJECTS) bram.ld
	$(LD) $(LDFLAGS) -Map $(APP).map -o $@ $(OBJECTS)
	chmod -x $@

$(APP).lst: $(APP).elf
	$(OBJDUMP) -h -S $< > $@

%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

%.o: %.S
	$(AS) $(AFLAGS) -c $< -o $@

# Atajo directo para grabar en la FPGA Colorlight i9 (offset 0x400000)
flash: $(APP).bin
	$(MAKE) -C ../.. fpga-fw FW=firmware/asm/$(APP).bin

# Firmware + bitstream en el orden correcto (grabar la flash borra la SRAM del FPGA, el bitstream va al final)
run: flash
	$(MAKE) -C ../.. fpga-prog

clean:
	rm -f *.o *.elf *.bin *.map *.lst *.hex
