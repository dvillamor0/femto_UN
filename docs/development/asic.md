---
title: "Flujo ASIC"
permalink: /development/asic/
lead: "De src/ a un GDS para Tiny Tapeout con LibreLane dentro de un contenedor, y qué hace cada flujo de GitHub Actions."
---

## Datos del proyecto {#proyecto}

Salen de `info.yaml`:

| Campo | Valor |
|---|---|
| Título | UNAL's RISCV |
| Descripción | Implementación de FemtoRV de Bruno Levy |
| Lenguaje | Verilog |
| Módulo superior | `tt_um_femto` |
| Tamaño | 8×2 tiles (un tile mide unos 167×108 µm) |
| Reloj | `clock_hz: 0` (sin frecuencia fija declarada); nominal de 25 MHz |
| Fuentes | `femto.v`, `MappedSPIMultidrop.v`, `perip_uart.v`, `uart.v`, `femtorv32_quark.v`, `femto_regfile.v`, `femto_miniram.v`, `sky130_sram_miniram_32x32_bb.v`, `femto_stackram.v`, `sky130_sram_stack_32x32_bb.v` |
| Versión de `info.yaml` | 6 |

Las fuentes deben estar en `src/` y listarse una por una. Cualquier archivo nuevo del diseño tiene que añadirse a `source_files`, y también a `SOC_SRC` en `test/Makefile` y a `FPGA_SRC` en el `Makefile` raíz.

## Configuración de síntesis {#config}

`src/config.json` es la configuración predeterminada de Tiny Tapeout para LibreLane. Los valores que importan para este diseño:

| Variable | Valor | Para qué |
|---|---|---|
| `CLOCK_PERIOD` | 25 (ns) | Restricción de temporización de la síntesis, equivalente a 40 MHz |
| `PL_TARGET_DENSITY_PCT` | 60 | Densidad objetivo del emplazamiento; súbela si falla con el error GPL-0302 |
| `PL_RESIZER_HOLD_SLACK_MARGIN` | 0,1 | Margen de *hold* en emplazamiento |
| `GRT_RESIZER_HOLD_SLACK_MARGIN` | 0,05 | Margen de *hold* en rutado global |
| `RUN_LINTER` | 1 | Ejecuta el linter (no se recomienda desactivarlo) |
| `RUN_CTS` | 1 | Síntesis del árbol de reloj |

El archivo marca como intocable todo lo que está bajo «DO NOT CHANGE ANYTHING BELOW THIS POINT». La restricción de 25 ns es independiente del reloj nominal de 25 MHz de la placa (40 ns): da margen frente al nominal.

## Macros SRAM {#macro}

El diseño usa **dos macros OpenRAM**, generadas a partir de `open_ram/*.py` y guardadas en `open_ram/macros/`. El banco de registros **ya no es una macro**: son flip-flops (`src/femto_regfile.v`).

| Macro | Palabras × bits | Uso | Tamaño | Posición en `config.json` | Instancia |
|---|---|---|---|---|---|
| `sky130_sram_stack_32x32` | 32 × 32, 1 puerto RW | RAM de pila en `0x0003_0000` (`femto_stackram.v`) | 310,68 × 160,5 µm | `[7.76, 59.84]` | `femto0.stackram.u_sram` |
| `sky130_sram_miniram_32x32` | 16 × 32, 1 puerto RW | Mini RAM en `0x0002_0000` (`femto_miniram.v`) | 309,6 × 154,65 µm | `[345, 59.84]` | `femto0.miniram.u_sram` |

Ambas tienen escritura por byte y orientación `N`. `VERILOG_DEFINES` de `src/config.json` vale `["FEMTO_MINI_STACK"]`, que instancia las dos; con `FEMTO_STACK` solo se instancia la pila (véase [SoC e interconexión]({{ '/development/soc/' | relative_url }}#miniram)). El tamaño de 8×2 mosaicos, 1292 × 225,76 µm según los comentarios de `open_ram/sram_stackram_config.py`, es el que permite alojar las dos macros; con 4×2 no cabían. En `info.yaml`, `source_files` lista los módulos de ambas y sus cajas negras para Yosys (`sky130_sram_miniram_32x32_bb.v` y `sky130_sram_stack_32x32_bb.v`).

Cada macro tiene en `open_ram/macros/` cuatro archivos: `.v` (modelo de simulación), `.lef`, `.gds` y `_TT_1p8V_25C.lib`.

`src/config.json` declara las dos en el bloque `MACROS` (con su `gds`, `lef`, `nl` e instancia) y las referencia en `EXTRA_LIBS`. Otros detalles de la configuración, con la causa que anotan sus propios comentarios:

| Variable | Valor | Por qué |
|---|---|---|
| `PL_TARGET_DENSITY_PCT` | 60 | Densidad de emplazamiento (antes 70) |
| `FP_PDN_MULTILAYER` | 1 | La malla de la macro (met4–met5) necesita *straps* en met5 para conectar `vccd1` y `vssd1`; con 0 OpenROAD falla con PDN-0232/PDN-0233 |
| `PDN_MACRO_CONNECTIONS` | `femto0.stackram.u_sram VPWR VGND vccd1 vssd1` y lo mismo para la mini RAM | Conecta los pines de alimentación de las macros |
| `FP_MACRO_HORIZONTAL_HALO` / `FP_MACRO_VERTICAL_HALO` | 5 / 0 | Halo alrededor de cada macro: 5 µm a los lados y ninguno arriba ni abajo |
| `ERROR_ON_MAGIC_DRC`, `MAGIC_CAPTURE_ERRORS` | `false` | Los errores de Magic DRC caen dentro de las macros OpenRAM (reglas de las bitcells SRAM que Magic no entiende) |

Las macros se colocan a `y = 59,84` µm (22 filas de 2,72 µm) para evitar una tira sin franja `VPWR` sobre la pila (errores PDN-0178/0179 de OpenROAD) y la pila a `x = 7,76` µm, el borde izquierdo del núcleo más el halo. El LEF y el GDS entran **solo** por `MACROS`: repetirlos en `EXTRA_LEFS` o `EXTRA_GDS_FILES` hace que KLayout falle con `Duplicate MACRO name`.

<div class="callout aviso" markdown="1">
**Restos de la macro del banco de registros.** Siguen en el repositorio `open_ram/sram_32x32_1rw1r_config.py` y los archivos `open_ram/macros/sky130_sram_32x32_1rw1r.*`, que ya no usa ningún objetivo de `make ram` ni `config.json`. El `open_ram/macros/README.md` sigue describiendo esa macro y diciendo que faltan su LEF, su GDS y su `.lib`. Además, `config.json` cita como respaldo un `src/config.stack_only.json` que no está en el repositorio.
</div>

### Generar las macros con `make ram` {#ram}

```bash
make ram-setup       # una vez: venv de OpenRAM y celdas SRAM de sky130 (necesita git y make en el host)
make ram             # genera las dos macros (ramstack y miniram)
make ram miniram     # o solo una: ramstack o miniram
```

`make ram-setup` copia el submódulo `openram/` a `build/openram-src` (el submódulo no se modifica). `make ram` ejecuta OpenRAM dentro de `podman` con la configuración `open_ram/sram_*_config.py` y copia el `.v`, el `.lef`, el `.gds` y el `.lib` resultantes a `open_ram/macros/`. Las configuraciones anotan por qué usan `words_per_row = 1`: con la mini RAM (16 palabras), 2 o 4 palabras por fila dejan menos de 16 filas y el decodificador jerárquico de OpenRAM falla (*Not enough rows*); con la pila, 2 falla el `supply_router` y 4 el decodificador.

La simulación usa los `.v` de esa carpeta. Para la FPGA, las dos RAM se sustituyen por `config/sky130_sram_miniram_32x32_fpga.v` y `config/sky130_sram_stack_32x32_fpga.v` (véase [Prototipo en FPGA]({{ '/development/fpga/' | relative_url }})).

## Endurecimiento con `make` {#harden}

El `Makefile` ejecuta cada paso dentro de `podman`, montando el proyecto en `/work` y el PDK en `/pdk` en modo de solo lectura:

```bash
make user-config   # genera la configuración de usuario
make harden        # síntesis, colocación y rutado, y GDS
make submission    # crea tt_submission y copia tt_um_femto.v a la raíz
make clean         # borra runs/ y tt-submission/
```

`make all` encadena los tres primeros. Variables útiles:

| Variable | Valor por defecto |
|---|---|
| `PDK` | `sky130A` |
| `PDK_ROOT` | `~/.volare` |
| `IMAGE` | `localhost/femto-librelane:2.4.2` |

<div class="callout aviso" markdown="1">
`make submission` sobrescribe `tt_um_femto.v` en la raíz con la *netlist* de compuertas. Ese archivo de varios MB (unos 3,7 MB en el último *commit*) no es RTL: no lo edites a mano. La netlist del repositorio puede ir por detrás de `config.json`: la última versionada solo instancia la macro de la RAM de pila.
</div>

## Los flujos de GitHub Actions {#ci}

| Flujo | Etapas | Qué comprueba |
|---|---|---|
| `gds` | `gds` → `precheck`, `gl_test` y `viewer` | Genera el GDS con `tt-gds-action`, pasa el *precheck* de Tiny Tapeout, repite una prueba a nivel de compuertas y publica un visor |
| `docs` | `docs` | Toma `docs/info.md` de la rama `gh_pages`, comprueba `info.yaml` y ese archivo con `tt_tool.py --check-docs` y construye el *datasheet* en PDF |
| `test` | `test` | Instala Icarus y cocotb, ejecuta `make acceptance JOBS=2` y publica la tabla de resultados en el resumen del *job* |
| `fpga` | `fpga` | *Bitstream* para ICE40UP5K; desactivado por defecto |

Todas las acciones apuntan a la versión `ttsky25b` de `tt-gds-action`.

## El datasheet: `docs/info.md` {#datasheet}

La acción `docs` espera el archivo `docs/info.md` con tres secciones en inglés (*How it works*, *How to test*, *External hardware*). La rama principal **no** tiene carpeta `docs/`: el archivo vive en esta rama (`gh_pages`) y el flujo `docs` de `.github/workflows/docs.yaml` lo copia a `docs/info.md` antes de llamar a la acción de Tiny Tapeout. Así hay una sola copia que mantener. Si falta, el flujo falla con un mensaje que lo indica; sin ese paso, `tt_tool.py --check-docs` termina con «Missing docs/info.md file».

El archivo está **excluido de Jekyll** (`exclude` en `_config.yml`) para que no se publique como página de este sitio. Cada vez que cambies la documentación de un modo que afecte al chip (mapa de memoria, pines, hardware externo), actualiza también `info.md`.

## Archivos auxiliares del diseño {#auxiliares}

- `src/sky130_vsdinv.lef`: macro LEF de un inversor (pines `A` e `Y`, 1,38 × 2,72 µm).
- `src/lint.sh`: ejecuta `verilator --lint-only -DSIM --timing -Wall` sobre todos los `.v` de `src/`.
- `src/config.json`: configuración de LibreLane descrita arriba.
