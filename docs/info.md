<!---
Datasheet de Tiny Tapeout. Lo consume la acción "docs" (en main, .github/workflows/docs.yaml, que copia este archivo
desde la rama gh_pages antes de ejecutar tt_tool.py); Jekyll lo excluye del sitio (ver _config.yml).
-->

## How it works

femto_UN is a minimal RISC-V system on chip: Bruno Levy's FemtoRV32 *Quark* core (RV32I, no M/C extensions) with no on-chip program memory.
Instructions are fetched from an external Quad-SPI flash (Fast Read Quad I/O, `0xEB`) and the main data memory is an external SPI RAM.
Both memories share SCK and IO0–IO3 on a single multi-drop bus, each with its own chip select, handled by one controller (`MappedSPIMultidrop`).
A UART (8N1) provides the console and one register bit drives an LED. The 32 core registers are built from flip-flops.
Two small OpenRAM SRAM macros sit on the chip (a 128-byte stack RAM and a 16-word mini RAM, no wait states), and an active-high interrupt request is available on `ui[3]`.

Memory map seen by the CPU:

| Address range | Target |
|---|---|
| `0x0000_0000` – `0x0000_FFFF` | SPI flash (code and constants); unmapped addresses alias to the flash |
| `0x0001_0000` – `0x0001_FFFF` | SPI RAM (data and stack, aligned 32-bit `lw`/`sw` only) |
| `0x0002_0000` – `0x0002_007F` | On-chip mini RAM (OpenRAM macro with 16 words = 64 B; the upper half of the 128 B window repeats the lower half). Byte, half-word and word accesses |
| `0x0003_0000` – `0x0003_007F` | On-chip stack RAM (OpenRAM macro, 32 words = 128 B). Byte, half-word and word accesses; reads outside the window return 0 |
| `0x0040_0000` | UART: `+0x08` data, `+0x10` status/control (bit 2 LED, bit 3 `tx_wr`, bit 0 `rx_ack`) |

Input `ui[3]` is the interrupt request (`IRQ`, active high); `ui[2]` is the UART receive line. Nominal clock: 25 MHz. Full documentation (in Spanish): https://dvillamor0.github.io/femto_UN/

## How to test

1. Compile a program with a `riscv64-unknown-elf-` toolchain (`-march=rv32i -mabi=ilp32`, see `test/firmware`) and program the resulting binary into the external flash at offset 0.
2. Connect the flash (with its Quad Enable bit set) and a SPI RAM with 3-byte addressing to the bidirectional pins, and a USB-serial dongle to TXD/RXD. Programs that keep their stack in the on-chip stack RAM (`sp = 0x0003_0080`) do not need the SPI RAM.
3. Release reset and open the serial port. The test program prints a banner and turns the LED on.

Note: the UART divider is derived from `clk_freq` in `femto.v` (25 MHz gives 217 clocks per bit, about 115 207 baud); at another clock the baud rate scales accordingly.

## External hardware

- Quad-SPI flash (W25Q family or compatible) and a SPI RAM with 3-byte addressing (23LC1024 family or compatible)
- One USB-serial dongle (3.3 V)
- One LED with a series resistor
