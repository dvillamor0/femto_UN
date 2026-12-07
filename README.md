# femto_UN

SoC RISC-V (FemtoRV32 *Quark*, RV32I) para [Tiny Tapeout](https://tinytapeout.com), sin memoria interna: ejecuta desde una flash QSPI externa, guarda datos en una RAM SPI y se comunica por UART. 4×2 tiles, sky130A, reloj nominal de 25 MHz.

📖 **Documentación: <https://dvillamor0.github.io/femto_UN/>**

## Mapa de memoria

| Rango | Destino |
|---|---|
| `0x0000_0000` – `0x0000_FFFF` | Flash QSPI (código) |
| `0x0001_0000` – `0x0001_FFFF` | RAM SPI (solo `lw`/`sw` alineados) |
| `0x0002_0000` – `0x0002_007F` | Mini RAM de 128 B (macro OpenRAM; incluida en el *tapeout* 6x2, se quita con `-DFEMTO_NO_MINI_STACK`) |
| `0x0003_0000` – `0x0003_007F` | RAM de pila de 128 B (ídem) |
| `0x0040_0000` | UART (`+0x08` datos, `+0x10` estado/control, bit 2 = LED) |

Fuera de esos 128 B, la mini RAM y la RAM de pila devuelven 0 en lectura.

Pines y registros: [Introducción](https://dvillamor0.github.io/femto_UN/user/introduccion/).

## Inicio rápido

```bash
# Pruebas (Icarus Verilog 12 + cocotb 2.0.0): 164 pruebas en 10 niveles
pip install -r test/requirements.txt
make -C test unit          # 72 pruebas unitarias, rápido
make -C test acceptance    # lo que corre el CI (JOBS=4 para paralelizar, T=<regex> para filtrar)
make -C test all           # todos los niveles y la tabla resumen

# Firmware de ejemplo → test/firmware/hello.bin (grabar en la flash: offset 0 en el ASIC, 0x400000 en la FPGA)
make -C test/firmware             # chip real: pila en la SPI RAM
make -C test/firmware RAMS=4      # con mini RAM y RAM de pila (FPGA)

# Macros SRAM de OpenRAM (podman + submódulo openram)
make ram-setup && make ram        # ramreg, ramstack y miniram (o solo alguna: make ram miniram)
```

Más detalle: [Herramientas](https://dvillamor0.github.io/femto_UN/tools/) · [Simulación y firmware](https://dvillamor0.github.io/femto_UN/user/simulacion/) · [Prueba en hardware](https://dvillamor0.github.io/femto_UN/user/hardware/)

## Probar en la FPGA Colorlight i9 v7.2 (ECP5 LFE5U-45F)

El código se ejecuta desde la **flash W25Q64 de la propia placa** (QSPI) y los datos van a una **SPI RAM externa**. El mismo envoltorio (`config/top_fpga.v`) sirve para las dos formas de sintetizar, sin modificar `tt_um_femto`:

| Origen | Comando | Salida |
|---|---|---|
| RTL (`src/femto.v` y archivos de `src/`) | `make fpga-bit` | `build/fpga_rtl/top_fpga.bit` |
| Netlist generada por Tiny Tapeout (`./tt_um_femto.v`) | `make fpga-bit-gl` | `build/fpga_gl/top_fpga.bit` |

Herramientas: `yosys`, `nextpnr-ecp5`, `ecppack` (prjtrellis) y `openFPGALoader`. En Ubuntu: `sudo apt install yosys nextpnr-ecp5 fpga-trellis openfpgaloader`.

Resultados de la compilación a 25 MHz: RTL ≈ 31–40 MHz máx.; netlist ≈ 25,7 MHz (usa `abc9`, el margen es pequeño). Si regeneras la netlist, `make` vuelve a generar `config/sky130_cells_fpga.v` (modelos de las celdas sky130 que usa).

### Conexiones

| Señal | Pin | Nota |
|---|---|---|
| `clk` | P3 | oscilador de 25 MHz |
| `rst_n` | K18 | activo en bajo, con pull-up |
| `led` | **L2** | LED de la placa; ver polaridad abajo |
| `uart_tx` / `uart_rx` | J17 / H18 | UART del DAPLink de la extboard (`/dev/ttyACM0`), 115 200 8N1 |
| Flash `CS#` | R2 | flash W25Q64 de la placa |
| Flash `IO0..IO3` | W2, V2, Y2, W1 | MOSI, MISO, WP#, HOLD# |
| Flash `SCK` | U3 (CCLK) | sin pin de usuario: sale por la primitiva `USRMCLK` |
| RAM `SCK` / `CS#` | C4 / A3 | SPI RAM externa |
| RAM `IO0..IO3` | D20, B19, A19, A18 | SI, SO, SIO2, SIO3 |

La RAM es externa y se cablea a estos pines (3,3 V, tierra común). Los pines de la flash ya vienen cableados en la placa.

**LED en L2:** por defecto se enciende con nivel bajo. Si en tu placa lo hace al revés, compila con `make fpga-bit LED_ACTIVE_HIGH=1` (y `fpga-bit-gl`). El LED sigue el bit 2 del registro de control de la UART (`0x0040_0010`) y **parpadea rápido** si no se pudo habilitar el modo Quad de la flash (ver abajo).

### Dónde vive el firmware en la flash

La flash también guarda el bitstream del FPGA desde la dirección 0 (200–260 KB comprimido), así que el firmware se coloca en **`0x400000` (4 MiB)**. El envoltorio suma ese offset al vuelo (pone a 1 el bit 22 de la dirección del comando de lectura `0xEB`), por eso funciona igual con el RTL y con la netlist. Para la CPU el firmware sigue empezando en la dirección `0`. Se enlaza igual que antes (`test/firmware`, origen `0x0`).

Si prefieres el firmware en la dirección `0` (bitstream solo por JTAG a SRAM), compila con `FW_OFFSET=0` y graba con `FW_OFFSET=0`.

### Firmware ensamblador sin SPI RAM (`firmware/asm`)

El bitstream de la FPGA se compila con `-DFEMTO_MINI_STACK -DFEMTO_RF_BRAM`: la **RAM de pila** (`0x0003_0000`–`0x0003_007F`, 128 B) y la **mini RAM** (`0x0002_0000`) son internas, así que **no hace falta la SPI RAM**. Reglas que cumplen `calculator.S` y `hello_world_femto_UN.S`:

- La instrucción de la dirección 0 no se ejecuta (la primera lectura tras el reset se pierde): el programa empieza con un `nop`.
- La pila va en la RAM de pila: `sp = 0x0003_0080`. **No** usar `sp = 0x10030` (SPI RAM, no existe en esta configuración).
- Las cadenas van en `.rodata` (flash, se leen con `lbu`); no hay `.data`/`.bss`, así que no se necesita copiar nada a la mini RAM.

```bash
make fpga-bit                                   # bitstream (QSPI + QE, sin FLASH_1BIT)
make -C firmware/asm APP=calculator             # -> firmware/asm/calculator.bin
make fpga-fw FW=firmware/asm/calculator.bin     # 1) grabar el firmware en 0x400000 y verificar
make fpga-prog                                  # 2) DESPUES cargar el bitstream en SRAM
# atajo: make -C firmware/asm APP=calculator run   (hace 1) y 2) en ese orden)
# lo mismo con APP=hello_world_femto_UN o APP=blink
```

**Orden importante:** `openFPGALoader -f` (grabar la flash) borra la SRAM del FPGA y al terminar recarga la FPGA desde la flash (donde no está este diseño). Por eso `make fpga-prog` va **siempre después** de `make fpga-fw`; si lo haces al revés el diseño desaparece y no sale nada por la UART ni parpadea el LED.

`calculator` pide tres caracteres (`3*4`, `8/2`), hace eco y escribe el resultado en 4 dígitos (`0012`, `0004`): `/` divide (entero, `x/0` da 65535) y cualquier otro operador multiplica. `blink` parpadea el LED y manda por la UART `1` (encendido) o `0` (apagado), cada uno con CR LF. `hello_world_femto_UN` repite `Hello World from femto UN`. `make fpga-bit` ya **no** define `-DFPGA_FLASH_1BIT`: `MappedSPIMultidrop` solo lee la flash con `0xEB` y con ese define la CPU no leía nada (`FLASH_1BIT=1` lo reactiva).

### Diagnóstico si no sale nada por la UART

`make fpga-prog FPGA_DEBUG=1` carga un bitstream que, además de la CPU, emite por la UART una **baliza propia** (independiente del firmware) cada ~335 ms:

```
D5 13000000 00A3
```

- `D<S>`: `S` = bit0 `init_done`, bit1 `init_fail` (QE no se pudo poner), bit2 ya se leyó el primer word de la flash. `D5` = todo bien.
- `13000000`: primer word entregado por la flash (4 bytes en orden de la flash). Con el firmware de este repo es `13000000` (`nop` en la dirección 0). `FFFFFFFF` = la flash no responde por IO2/IO3 o se lee otra zona; `00000000` = entradas a 0.
- `00A3`: número de lecturas de flash; si crece entre balizas, la CPU está ejecutando.
- El LED parpadea lento hasta que se lee el primer word, y después sigue al bit LED de la CPU (rápido = QE falló).

Interpretación:

| Lo que ves | Significa |
|---|---|
| No llega ni la baliza | El pin `uart_tx` o la conexión no son los correctos: prueba `make fpga-prog FPGA_DEBUG=1 UART_SWAP=1` (intercambia J17/H18) |
| Baliza con `D1`/`D3`, sin word | `D3`: QE no se pudo escribir. `D1` y word 0: la flash no entrega datos (¿firmware en `0x400000`? ¿IO2/IO3 sin conectar en tu placa?) |
| Baliza con `D5 13000000` pero el programa no habla | La flash y la UART están bien; es el firmware o el RX/TX del programa |
| `D5` con otro word | Hay otra cosa en `0x400000`: regraba el firmware (`fpga-fw`) **antes** de `fpga-prog` |

Cada combinación se compila en su propio directorio (`build/fpga_rtl`, `_dbg`, `_swap`, `_dbg_swap`). `UART_SWAP=1` también sirve sin `FPGA_DEBUG` para el diseño normal.

### Arranque: bit QE de la flash

La lectura QSPI exige el bit QE (Quad Enable) de la W25Q64. El módulo `config/flash_qe_init.v` lo comprueba al arrancar y, si está a 0, lo pone a 1 (escritura no volátil, ocurre una sola vez en la vida de la flash) antes de soltar la CPU. Si no lo logra (flash protegida contra escritura), la CPU queda en reset y el LED parpadea rápido; ver la solución abajo.

### Paso a paso

1. **Conecta** la i9 al programador JTAG y la alimentación; conecta el USB-serie a `uart_tx`/`uart_rx` y la SPI RAM.
2. **Compila** el bitstream que quieras probar:
   ```bash
   make fpga-bit        # RTL (femto.v)
   make fpga-bit-gl     # netlist (tt_um_femto.v)
   ```
3. **Graba el firmware** en la W25Q64 (un `.bin` crudo, por ejemplo el de ejemplo):
   ```bash
   make -C test/firmware                   # genera test/firmware/hello.bin
   make fpga-fw FW=test/firmware/hello.bin # escribe en 0x400000 y verifica
   ```
   Para cualquier otro firmware: `make fpga-fw FW=ruta/mi_programa.bin`. No borra el bitstream.
4. **Carga el diseño**, de forma temporal o permanente:
   ```bash
   make fpga-prog       # RTL  → SRAM (se pierde al apagar)
   make fpga-prog-gl    # netlist → SRAM
   make fpga-flash      # RTL  → flash, offset 0 (arranca solo al encender)
   make fpga-flash-gl   # netlist → flash
   ```
5. **Abre la UART** con el baudio de la tabla de abajo (8N1) y observa la salida. Pulsa `rst_n` para reiniciar la CPU.

Notas de `openFPGALoader`: la placa se selecciona con `-b colorlight-i9` (cable por defecto `cmsisdap`). Con otro programador usa `make ... FPGA_CABLE=<cable>` (`openFPGALoader --list-cables`). Si la escritura en flash falla por protección, desbloquéala una vez con `openFPGALoader -b colorlight-i9 --unprotect-flash`.

### Baudios de la UART

El RTL de `src/` usa 115 200 baudios (217 ciclos por bit a 25 MHz). El `tt_um_femto.v` de la raíz es el resultado de una síntesis anterior y puede salir a otro valor (la nota previa del repositorio indicaba ≈130 208 baudios): si ves caracteres basura, prueba con 130 208 y regenera la netlist con `make submission` para que coincida con `src/`.

### Problemas frecuentes

| Síntoma | Causa probable |
|---|---|
| LED parpadea rápido, no hay salida | No se pudo poner QE=1 (flash protegida). Ejecuta `--unprotect-flash` y reinicia |
| Sin salida por la UART | Firmware no grabado en `0x400000` (o compilado con otro `FW_OFFSET`), baudio equivocado, RX/TX cruzados |
| LED siempre invertido | Usa `LED_ACTIVE_HIGH=1` |
| Salida en la UART pero datos de RAM mal | Revisa cableado y alimentación de la SPI RAM |

## Estructura

| Ruta | Contenido |
|---|---|
| `src/` | RTL del diseño |
| `src/` (memorias) | `femto_regfile_latch.v` (banco de registros de latches sky130, 31 palabras, un solo árbol de lectura), `femto_miniram.v` y `femto_stackram.v` (macros OpenRAM 1RW). `femto_regfile_sram.v` (macro 1rw1r) queda como referencia y ya no se usa en el *tapeout* |
| `open_ram/` | Configuraciones de OpenRAM y macros generadas (`.v`, `.lef`, `.gds`, `.lib`) en `open_ram/macros/` |
| `test/` | Suite cocotb + banco Verilog (`test/tb/`), niveles `unit`, `integration`, `functional`, `e2e`, `acceptance`, y firmware de ejemplo |
| `config/` | Envoltorio, pines, arranque de la flash y modelos de celdas para la FPGA Colorlight i9 |
| `tools/` | `gen_sky130_cells.py`: modelos de celdas sky130 para sintetizar la netlist en la FPGA |
| `info.yaml` | Metadatos de Tiny Tapeout |

Diseño: [Bus SPI multidrop](https://dvillamor0.github.io/femto_UN/development/spi-multidrop/) · [UART](https://dvillamor0.github.io/femto_UN/development/uart/) · [FPGA](https://dvillamor0.github.io/femto_UN/development/fpga/) · [Flujo ASIC](https://dvillamor0.github.io/femto_UN/development/asic/)

## Estado

En la FPGA el firmware vive en la flash en `0x400000` (ver sección anterior). La RAM SPI no admite accesos de byte ni media palabra. El *tapeout* es de **6x2** teselas (die 1030,40 × 225,76 µm): el banco de registros es de **latches sky130** (`femto_regfile_latch.v`; mismos ciclos que la macro 1rw1r anterior: dirección en `WAIT_INSTR`, datos en `READ_REGS`) y la mini RAM y la RAM de pila son dos macros OpenRAM 1RW de 310,68 × 160,5 µm colocadas junto al borde superior del core. En la FPGA el banco usa la RAM de la Lattice (`-DFEMTO_RF_BRAM`, igual que antes con la macro).

Variantes del banco de registros (`src/femto_regfile_latch.v`): por defecto celdas `sky130_fd_sc_hd__dlclkp_1` + `dlxtp_1` instanciadas (silicio); `-DFEMTO_RF_LATCH_BEHAV` el mismo circuito en RTL comportamental (pruebas); `-DFEMTO_RF_BRAM` RAM de la ECP5 (FPGA, ≈2.000 LUT y 4 EBR en total); `-DFEMTO_RF_FLOP` flip-flops (referencia, ≈7.200 LUT). Síntesis con Yosys + sky130_fd_sc_hd tt: banco ≈ 26.000 µm² (992 latches, 31 compuertas de reloj), diseño completo ≈ 50.900 µm² de celdas estándar, sin contar las macros.

**Suite de pruebas:** en la última ejecución completa pasaron 157 de 164. Los 7 fallos conocidos son el defecto DEF-S3 (6 pruebas) y `REQ-05a`, que mide la UART con un reloj de 24 MHz. Detalles en [Limitaciones conocidas](https://dvillamor0.github.io/femto_UN/development/limitaciones/) y [Verificación](https://dvillamor0.github.io/femto_UN/development/verificacion/).

## Licencia y créditos

Proyecto de la Universidad Nacional de Colombia, bajo la dirección del profesor **Carlos Camargo Bareño** ([repositorio original](https://github.com/cicamargoba/femto_UN)). Licencia Apache-2.0.

Basado en [FemtoRV32](https://github.com/BrunoLevy/learn-fpga) de Bruno Levy.