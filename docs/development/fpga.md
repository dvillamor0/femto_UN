---
title: "Prototipo en FPGA"
permalink: /development/fpga/
lead: "El mismo RTL de src/ (o la netlist de Tiny Tapeout) sintetizado para la Colorlight i9 (Lattice ECP5), con un envoltorio que usa la flash de la propia placa y una SPI RAM externa opcional."
---

## Qué se sintetiza {#que-se-sintetiza}

| Elemento | Valor |
|---|---|
| Placa | Colorlight i9 v7.2 |
| FPGA | Lattice ECP5 LFE5U-45F-6BG381C (`--45k --package CABGA381 --speed 6`) |
| Reloj | 25 MHz de la placa (pin P3) |
| Módulo superior | `top_fpga` (`config/top_fpga.v`) |
| Fuentes (RTL) | `src/femto.v`, `src/femtorv32_quark.v`, `src/femto_regfile.v`, `src/femto_miniram.v`, `src/femto_stackram.v`, `config/sky130_sram_miniram_32x32_fpga.v`, `config/sky130_sram_stack_32x32_fpga.v`, `src/perip_uart.v`, `src/uart.v`, `src/MappedSPIMultidrop.v`, `config/top_fpga.v`, `config/flash_qe_init.v` |
| Definiciones | `-DFEMTO_MINI_STACK` (siempre); `-DFW_AT_ZERO` si `FW_OFFSET=0`; `-DLED_ACTIVE_HIGH` si `LED_ACTIVE_HIGH=1`; `-DFPGA_DEBUG` si `FPGA_DEBUG=1`; `-DFPGA_FLASH_1BIT` si `FLASH_1BIT=1` (valor por defecto del `Makefile`) |
| Restricciones | `config/colorlight_i9.lpf` |

El mismo envoltorio sirve para dos orígenes del diseño, sin modificar `tt_um_femto`:

| Origen | Comando | Salida |
|---|---|---|
| RTL (`src/`) | `make fpga-bit` | `build/fpga_rtl/top_fpga.bit` |
| Netlist de Tiny Tapeout (`tt_um_femto.v` de la raíz) | `make fpga-bit-gl` | `build/fpga_gl/top_fpga.bit` |

Con la netlist, el `Makefile` añade `config/sky130_cells_fpga.v`, que contiene modelos funcionales de las celdas sky130 que la netlist usa; los genera `tools/gen_sky130_cells.py` y se regeneran solos si cambia la netlist. Según el `README` del repositorio, a 25 MHz el RTL llega a unos 31–40 MHz y la netlist a unos 25,7 MHz (se sintetiza con `abc9` y el margen es pequeño).

<div class="callout nota" markdown="1">
**La netlist del repositorio puede ir por detrás de `src/`.** `tt_um_femto.v` es el resultado de la última ejecución de `make submission`; si cambias `src/` o `src/config.json`, regénerala antes de usar `make fpga-bit-gl`. Con la netlist, la velocidad de la UART también es la de aquella síntesis.
</div>

## Banco de registros y RAMs en la FPGA {#rams}

- **Banco de registros:** son flip-flops (`src/femto_regfile.v`) y se sintetizan tal cual; ya no hay sustituto en `config/`.
- **Mini RAM y RAM de pila:** en el chip son macros OpenRAM (`sky130_sram_miniram_32x32` y `sky130_sram_stack_32x32`); en la FPGA esas macros no existen. `config/sky130_sram_miniram_32x32_fpga.v` y `config/sky130_sram_stack_32x32_fpga.v` definen módulos **con el mismo nombre e interfaz** y un comportamiento equivalente, escritos con matrices que Yosys puede sintetizar. Así `femto_miniram.v`, `femto_stackram.v` y el núcleo son idénticos en ASIC, simulación y FPGA. No llevan retardos ni valores `X`, por lo que son más permisivos que los modelos de simulación.

<div class="callout nota" markdown="1">
**La FPGA compila con `FEMTO_MINI_STACK`**, así que incluye la mini RAM (`0x0002_0000`, 16 palabras) y la RAM de pila (`0x0003_0000`, 128 B) y **no necesita la SPI RAM** si el firmware solo usa esas dos (por ejemplo, los programas de `firmware/asm`, con `sp = 0x0003_0080`). Un programa que ponga la pila en la SPI RAM, como el `hello.c` de `test/firmware` por defecto, sí necesita la RAM externa. El firmware con pila interna se compila con `make -C test/firmware RAMS=4`.
</div>

## Comandos {#comandos}

```bash
make fpga-synth      # Yosys → build/fpga_rtl/top_fpga.json
make fpga-pnr        # nextpnr-ecp5 → build/fpga_rtl/top_fpga.config
make fpga-bit        # ecppack → build/fpga_rtl/top_fpga.bit   (fpga-bit-gl: con la netlist)
make fpga-fw FW=x.bin   # graba el firmware (.bin crudo) en la flash en FW_OFFSET y lo verifica
make fpga-prog       # openFPGALoader: bitstream a SRAM, volátil   (fpga-prog-gl: netlist)
make fpga-flash      # openFPGALoader -f: bitstream a la flash, offset 0   (fpga-flash-gl: netlist)
make fpga-clean      # borra build/
```

Variables del `Makefile`:

| Variable | Valor por defecto | Efecto |
|---|---|---|
| `FW` | `test/firmware/hello.bin` | Archivo que graba `make fpga-fw` |
| `FW_OFFSET` | `0x400000` | Posición del firmware en la flash; `0` lo coloca al principio (el bitstream se carga solo por JTAG) |
| `LED_ACTIVE_HIGH` | `0` | `1` si el LED de L2 enciende con nivel alto |
| `FLASH_1BIT` | `1` | Lectura de la flash en SPI de 1 bit (`0x03`); con `0`, QSPI con `0xEB` |
| `FPGA_DEBUG` | `0` | `1` añade una baliza por la UART independiente de la CPU |
| `UART_SWAP` | `0` | `1` intercambia los pines `uart_tx` y `uart_rx` |
| `NETLIST` | `tt_um_femto.v` | Netlist alternativa para `fpga-bit-gl` |
| `FPGA_CABLE` | (el de la placa, `cmsisdap`) | Otro programador, p. ej. `ft232`; véase `openFPGALoader --list-cables` |

Cada combinación de `FPGA_DEBUG` y `UART_SWAP` se compila en su propio directorio (`build/fpga_rtl`, `_dbg`, `_swap`, `_dbg_swap`). Los registros de Yosys y nextpnr quedan en `yosys.log` y `nextpnr.log` dentro de ese directorio. Las herramientas son `yosys`, `nextpnr-ecp5`, `ecppack` (prjtrellis) y `openFPGALoader`.

## Dónde vive el firmware en la flash {#firmware}

La flash W25Q64 de la placa también guarda el bitstream desde la dirección 0 (unos 200–260 KB comprimido), así que el firmware se coloca por defecto en **`0x400000` (4 MiB)**. Para la CPU sigue empezando en la dirección 0: el envoltorio fuerza a 1 el bit 22 de la dirección del comando de lectura al vuelo (`force_a22`), de modo que funciona igual con el RTL y con la netlist. Con `FW_OFFSET=0` (en `make fpga-fw` y en la compilación) el firmware va a la dirección 0 y el bitstream solo se carga por JTAG.

El orden importa: `make fpga-fw` graba la flash con `openFPGALoader -f`, lo que borra la SRAM de la FPGA y, al terminar, la recarga desde la flash (donde este diseño no está). Por eso **`make fpga-prog` va siempre después de `make fpga-fw`**. Los programas de `firmware/asm` tienen el atajo `make -C firmware/asm APP=<nombre> run`, que hace los dos pasos en ese orden; véase [Prueba en hardware]({{ '/user/hardware/' | relative_url }}#asm).

## El envoltorio `top_fpga` {#envoltorio}

Hace de adaptador entre la interfaz de Tiny Tapeout y los pines de la FPGA:

- `ui_in[2]` ← `uart_rx` y `ui_in[3]` ← `irq` (pin D1, con *pull-down*); el resto de entradas dedicadas, a 0. La línea de interrupción, por tanto, **sí está conectada** en la placa.
- `uo_out[0]`, `[1]`, `[2]` → `spi_sck`, `spi_cs_flash_n`, `spi_cs_ram_n`; `uo_out[6]` → `led`; `uo_out[7]` → `uart_tx`.
- **Dos buses triestado separados** a partir de `uio_out[3:0]` y `uio_oe[3:0]`: `flash_io[3:0]` (la flash de la placa) y `ram_io[3:0]` (la SPI RAM externa). El SoC lee de la flash si su `CS#` está activo y de la RAM en caso contrario.
- `ram_sck` es el `SCK` del SoC. El `SCK` de la flash **no tiene pin de usuario**: sale por el pin dedicado `CCLK` (U3) y solo se alcanza con la primitiva `USRMCLK`, que `top_fpga` instancia.
- `uio_in[7:4]` a 0 y `ena` a 1.

## Arranque {#arranque}

Antes de soltar la CPU, el envoltorio hace tres cosas:

1. **Reset de arranque** de unos 42 ms (2<sup>20</sup> ciclos de 25 MHz); la CPU solo arranca cuando se han cumplido el reset de arranque, `rst_n` en alto e `init_done`.
2. **Despertar `USRMCLK`:** envía unos ciclos de reloj con `CS#` de la flash en 1, porque el primer par de flancos tras la configuración se pierde al despertar el multiplexor de `CCLK`.
3. **Bit QE de la flash** (solo con lectura QSPI, `FLASH_1BIT=0`): `config/flash_qe_init.v` lee el registro de estado 2 (`0x35`) y, si QE vale 0, lo pone a 1 (`0x06`, `0x31`, sondeo de `WIP` con `0x05` y verificación). QE es no volátil: solo se escribe una vez en la vida de la flash. Si no lo consigue (flash protegida contra escritura), `init_fail` deja a la CPU en reset y el LED parpadea rápido; se soluciona con `openFPGALoader -b colorlight-i9 --unprotect-flash`.

Con `FLASH_1BIT=1` el controlador `MappedSPIMultidrop` lee la flash en SPI de 1 bit con el comando `0x03` (véase [Bus SPI multidrop]({{ '/development/spi-multidrop/' | relative_url }}#fpga-1bit)), no se usan IO2 ni IO3 y `flash_qe_init` no se instancia. Los comentarios de `top_fpga.v` señalan que en la v7.2 los pines `WP#` y `HOLD#` de la W25Q64 no llegan a la FPGA.

## Pines {#pines}

Según `config/colorlight_i9.lpf`, todos en LVCMOS33:

| Señal | Sitio | Observaciones |
|---|---|---|
| `clk` | P3 | 25 MHz |
| `rst_n` | K18 | *pull-up*; activo en bajo |
| `irq` | D1 | *pull-down*; petición de interrupción (`ui[3]`) |
| `led` | L2 | LED de la placa; por defecto enciende con nivel bajo (`LED_ACTIVE_HIGH=1` lo invierte) |
| `uart_tx` | J17 | UART del DAPLink de la extboard (`/dev/ttyACM0`), 115 200 8N1 |
| `uart_rx` | H18 | *pull-up* |
| `flash_cs_n` | R2 | Flash W25Q64 de la placa |
| `flash_io[0]` | W2 | IO0 (MOSI) |
| `flash_io[1]` | V2 | IO1 (MISO) |
| `flash_io[2]` | Y2 | IO2 / WP#, *pull-up* |
| `flash_io[3]` | W1 | IO3 / HOLD#, *pull-up* |
| `ram_sck` | C4 | Flanco rápido |
| `ram_cs_n` | A3 | |
| `ram_io[0]` | D20 | IO0 (SI) |
| `ram_io[1]` | B19 | IO1 (SO) |
| `ram_io[2]` | A19 | IO2, *pull-up* |
| `ram_io[3]` | A18 | IO3, *pull-up* |

La SPI RAM es externa: se cablea a los pines `ram_*` (3,3 V y tierra común). Los *pull-up* de `ram_io[2]` y `ram_io[3]` mantienen `WP#` y `HOLD#` inactivos cuando la FPGA no maneja esas líneas. Los pines de la flash ya vienen cableados en la placa. El LED sigue el bit 2 del registro de control de la UART (`0x0040_0010`).

![imagen obtenida de https://github.com/wuxx/Colorlight-FPGA-Projects](https://raw.githubusercontent.com/wuxx/Colorlight-FPGA-Projects/refs/heads/master/doc/i5-extboard-pinout.png)

## Diagnóstico con `FPGA_DEBUG=1` {#debug}

`make fpga-prog FPGA_DEBUG=1` carga un bitstream que, además de la CPU, emite por la UART una **baliza propia** (independiente del firmware) cada unos 335 ms:

```text
D5 13000000 00A3
```

| Campo | Significado |
|---|---|
| `D<S>` | `S`: bit 0 `init_done`, bit 1 `init_fail`, bit 2 ya se leyó el primer *word* de la flash. `D5` = todo bien |
| `13000000` | Primer *word* que entregó la flash (bytes en el orden de la flash). Con el firmware del repositorio es `13000000`, el `nop` de la dirección 0. `FFFFFFFF`: la flash no responde o se lee otra zona; `00000000`: entradas a 0 |
| `00A3` | Número de lecturas de flash; si crece entre balizas, la CPU está ejecutando |

Con la baliza activa, el LED parpadea lento hasta leer el primer *word* y después sigue al bit de LED de la CPU (rápido = QE falló).

| Lo que ves | Significa |
|---|---|
| No llega ni la baliza | El pin `uart_tx` o la conexión no son los correctos: prueba `make fpga-prog FPGA_DEBUG=1 UART_SWAP=1` |
| Baliza con `D1`/`D3`, sin *word* | `D3`: QE no se pudo escribir. `D1` y *word* 0: la flash no entrega datos (¿firmware en `0x400000`?) |
| `D5 13000000` pero el programa no habla | La flash y la UART están bien; es el firmware o el RX/TX del programa |
| `D5` con otro *word* | Hay otra cosa en `0x400000`: regraba el firmware (`fpga-fw`) **antes** de `fpga-prog` |

`UART_SWAP=1` también sirve sin `FPGA_DEBUG` para el diseño normal.

## El lazo combinacional {#lazo}

El RTL contiene un **lazo combinacional** entre `MappedSPIMultidrop` y la CPU (`writeBack` y `aluWr`). Sin ayuda, `nextpnr` aborta el análisis de tiempos.
Por eso el `Makefile` le pasa `--ignore-loops` (variable `FPGA_PNR_OPT`).

<div class="callout nota" markdown="1">
`--ignore-loops` evita el aborto, pero el análisis de tiempos de `nextpnr` deja de ser concluyente para ese camino. Conviene validar el diseño en la placa y no fiarse solo del informe de frecuencia.
</div>

## Flujo del CI {#ci}

El flujo `fpga` de GitHub Actions apunta a una **ICE40UP5K** (la plataforma de simulación de Tiny Tapeout) y está desactivado por defecto con `branches: none`. No genera el *bitstream* de la Colorlight.
