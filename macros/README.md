# Macro OpenRAM del banco de registros (sky130_sram_32x32_1rw1r)

32 palabras x 32 bits, puerto 0 lectura/escritura + puerto 1 solo lectura
("dual access" de OpenRAM): rs1 y rs2 se leen a la vez.

Archivos que debe haber en esta carpeta (los referencian `src/config.json`
y `info.yaml`):

| Archivo | Origen | Estado en este commit |
|---|---|---|
| `sky130_sram_32x32_1rw1r.v` | modelo funcional (simulación) | **modelo de sustitución escrito a mano** |
| `sky130_sram_32x32_1rw1r.lef` | OpenRAM | falta: generar con `open_ram/sram_32x32_1rw1r_config.py` |
| `sky130_sram_32x32_1rw1r.gds` | OpenRAM | falta |
| `sky130_sram_32x32_1rw1r_TT_1p8V_25C.lib` | OpenRAM | falta |

El blackbox para Yosys está en `src/sky130_sram_32x32_1rw1r_bb.v`.

Al generar la macro, copiar aquí el `.v`, `.lef`, `.gds` y `.lib` producidos (el `.v`
de OpenRAM reemplaza al modelo de sustitución) y comprobar que los pines del LEF
coinciden con el blackbox. Si OpenRAM genera columna de reserva para la celda
dual-port aparecerán `spare_wen0` y buses de 33 bits: habría que ajustar blackbox,
wrapper y modelo.

## Mini RAM y RAM de pila (sky130_sram_miniram_32x32, sky130_sram_stack_32x32)

Dos macros OpenRAM 1RW de 32x32 (128 B cada una, wmask por byte, columna de reserva:
`spare_wen0`, din0/dout0 de 33 bits). Mismos cuatro archivos por macro que el banco de
registros (`.v` modelo de sustitución a mano, `.lef`, `.gds`, `_TT_1p8V_25C.lib` pendientes).
Se generan las tres con `make ram` (o `make ram ramreg|ramstack|miniram`), que copia aquí
los resultados de OpenRAM. Las posiciones en `src/config.json` son PROVISIONALES.

| Dirección | Contenido | Selección (`cs`) |
|---|---|---|
| `0x0000_0000` | SPI flash (código) | `cs[0]` |
| `0x0001_0000` | SPI RAM (datos grandes, `.spiram`) | `cs[6]` |
| `0x0002_0000`–`0x0002_007F` | mini RAM (.data/.bss) | `cs[1]` |
| `0x0003_0000`–`0x0003_007F` | RAM de pila (`sp` = `0x0003_0080`) | `cs[2]` |
| `0x0040_0000` | UART | `cs[5]` |
