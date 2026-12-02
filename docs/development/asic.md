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
| Tamaño | 4×2 tiles (un tile mide unos 167×108 µm) |
| Reloj | `clock_hz: 0` (sin frecuencia fija declarada); nominal de 25 MHz |
| Fuentes | `femto.v`, `MappedSPIMultidrop.v`, `perip_uart.v`, `uart.v`, `femtorv32_quark.v`, `femto_regfile_sram.v`, `sky130_sram_32x32_1rw1r_bb.v` |
| Versión de `info.yaml` | 6 |

Las fuentes deben estar en `src/` y listarse una por una. Cualquier archivo nuevo del diseño tiene que añadirse a `source_files`, y también a `SOC_SRC` en `test/Makefile` y a `FPGA_SRC` en el `Makefile` raíz.

## Configuración de síntesis {#config}

`src/config.json` es la configuración predeterminada de Tiny Tapeout para LibreLane. Los valores que importan para este diseño:

| Variable | Valor | Para qué |
|---|---|---|
| `CLOCK_PERIOD` | 25 (ns) | Restricción de temporización de la síntesis, equivalente a 40 MHz |
| `PL_TARGET_DENSITY_PCT` | 70 | Densidad objetivo del emplazamiento; súbela si falla con el error GPL-0302 |
| `PL_RESIZER_HOLD_SLACK_MARGIN` | 0,1 | Margen de *hold* en emplazamiento |
| `GRT_RESIZER_HOLD_SLACK_MARGIN` | 0,05 | Margen de *hold* en rutado global |
| `RUN_LINTER` | 1 | Ejecuta el linter (no se recomienda desactivarlo) |
| `RUN_CTS` | 1 | Síntesis del árbol de reloj |

El archivo marca como intocable todo lo que está bajo «DO NOT CHANGE ANYTHING BELOW THIS POINT». La restricción de 25 ns es independiente del reloj nominal de 25 MHz de la placa (40 ns): da margen frente al nominal.

## Macros SRAM {#macro}

El diseño usa **tres macros OpenRAM** de 32 palabras × 32 bits, generadas a partir de `open_ram/*.py` y guardadas en `open_ram/macros/`:

| Macro | Puertos | Uso | ¿En el *tapeout*? |
|---|---|---|---|
| `sky130_sram_32x32_1rw1r` | 1 lectura/escritura + 1 solo lectura | Banco de registros del núcleo (`femto_regfile_sram.v`) | Sí |
| `sky130_sram_miniram_32x32` | 1 lectura/escritura | Mini RAM de 128 B en `0x0002_0000` (`femto_miniram.v`) | No |
| `sky130_sram_stack_32x32` | 1 lectura/escritura | RAM de pila de 128 B en `0x0003_0000` (`femto_stackram.v`) | No |

Las dos últimas solo se instancian si se define `FEMTO_MINI_STACK` (pruebas y FPGA). **No caben en el *tapeout* de 4×2 mosaicos**, que solo aloja la macro del banco de registros y la lógica; por eso no están en `source_files` de `info.yaml` ni en `MACROS` de `src/config.json`.

`src/config.json` declara la macro del banco de registros en el bloque `MACROS` y la coloca en `femto0.CPU.regfile.u_sram`, en la posición `[15, 11]` con orientación `N`. Referencia sus archivos mediante `EXTRA_LEFS`, `EXTRA_GDS_FILES` y `EXTRA_LIBS`, y conecta su alimentación con `PDN_MACRO_CONNECTIONS` (`vccd1` y `vssd1`). Para Yosys existe una caja negra en `src/sky130_sram_32x32_1rw1r_bb.v`.

Cada macro tiene en `open_ram/macros/` cuatro archivos: `.v` (modelo de simulación), `.lef`, `.gds` y `_TT_1p8V_25C.lib`.

<div class="callout aviso" markdown="1">
**El `.v` del banco de registros sigue siendo un modelo escrito a mano.** Su cabecera dice «MODELO FUNCIONAL DE SUSTITUCION» y pide reemplazarlo por el que genera OpenRAM; los `.v` de la mini RAM y de la pila sí son salida de OpenRAM. El `open_ram/macros/README.md` también está desactualizado: sigue diciendo que faltan el LEF, el GDS y el `.lib`, que ya están en la carpeta.
</div>

### Generar las macros con `make ram` {#ram}

```bash
make ram-setup       # una vez: venv de OpenRAM y celdas SRAM de sky130 (necesita git y make en el host)
make ram             # genera las tres macros
make ram ramreg      # o solo una: ramreg, ramstack o miniram
```

`make ram-setup` copia el submódulo `openram/` a `build/openram-src` (el submódulo no se modifica). `make ram` ejecuta OpenRAM dentro de `podman` con la configuración `open_ram/sram_*_config.py` y copia el `.v`, el `.lef`, el `.gds` y el `.lib` resultantes a `open_ram/macros/`.

La simulación usa los `.v` de esa carpeta. Para la FPGA, el banco de registros se sustituye por `config/sky130_sram_32x32_1rw1r_fpga.v` (véase [Prototipo en FPGA]({{ '/development/fpga/' | relative_url }})).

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
`make submission` sobrescribe `tt_um_femto.v` en la raíz con la *netlist* de compuertas. Ese archivo de unos 2,8 MB no es RTL: no lo edites a mano ni lo uses en la FPGA.
</div>

## Los flujos de GitHub Actions {#ci}

| Flujo | Etapas | Qué comprueba |
|---|---|---|
| `gds` | `gds` → `precheck`, `gl_test` y `viewer` | Genera el GDS con `tt-gds-action`, pasa el *precheck* de Tiny Tapeout, repite una prueba a nivel de compuertas y publica un visor |
| `docs` | `docs` | Construye el *datasheet* con `docs/info.md` |
| `test` | `test` | Instala Icarus y cocotb, ejecuta `make acceptance JOBS=2` y publica la tabla de resultados en el resumen del *job* |
| `fpga` | `fpga` | *Bitstream* para ICE40UP5K; desactivado por defecto |

Todas las acciones apuntan a la versión `ttsky25b` de `tt-gds-action`.

## El datasheet: `docs/info.md` {#datasheet}

La acción `docs` espera el archivo `docs/info.md` con tres secciones en inglés (*How it works*, *How to test*, *External hardware*). En esta carpeta ya hay uno,
y está **excluido de Jekyll** (`exclude` en `_config.yml`) para que no se publique como página de este sitio.

## Archivos auxiliares del diseño {#auxiliares}

- `src/sky130_vsdinv.lef`: macro LEF de un inversor (pines `A` e `Y`, 1,38 × 2,72 µm).
- `src/lint.sh`: ejecuta `verilator --lint-only -DSIM --timing -Wall` sobre todos los `.v` de `src/`.
- `src/config.json`: configuración de LibreLane descrita arriba.
