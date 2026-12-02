# Compilar firmware para femto_UN:   make   ->  hello.bin  (imagen para la flash, dirección 0)
CROSS ?= riscv64-unknown-elf-
CFLAGS = -march=rv32i -mabi=ilp32 -O2 -ffreestanding -fno-builtin -fno-stack-protector -fomit-frame-pointer -Wall \
         -msmall-data-limit=0 -fdata-sections -ffunction-sections
# RAMS=1 (defecto): chip 4x2, pila en la SPI RAM | RAMS=4: con mini RAM y RAM de pila (FPGA / tests con FEMTO_MINI_STACK)
RAMS ?= 1
ifeq ($(RAMS),4)
CRT0 = crt0.S
LDS  = link.ld
else
CRT0 = crt0_spiram.S
LDS  = link_spiram.ld
endif
LDFLAGS = -nostdlib -T $(LDS) -Wl,--gc-sections -Wl,--no-relax
hello.bin: hello.elf ; $(CROSS)objcopy -O binary $< $@
hello.elf: $(CRT0) hello.c $(LDS) ; $(CROSS)gcc $(CFLAGS) $(LDFLAGS) $(CRT0) hello.c -o $@ -lgcc
dis: hello.elf ; $(CROSS)objdump -d $<
clean: ; rm -f *.elf *.bin
# comprobación de la política de memoria (tamaño por región y símbolos):  make map
map: hello.elf ; $(CROSS)size -A $< ; $(CROSS)nm -n $< | grep -E "_stack_top|_data_|_bss_"
