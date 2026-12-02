---
title: "Cómo crear tests"
permalink: /development/crear-tests/
lead: "Guía práctica para añadir pruebas a la suite: elegir el nivel, escribir el programa en el banco Verilog, comprobarlo desde cocotb, registrar el archivo en el Makefile y depurar cuando falla."
---

Esta guía asume que ya puedes ejecutar `make -C test unit` (ver [Simulación y firmware]({{ '/user/simulacion/' | relative_url }})) y que conoces el reparto de trabajo descrito en [Banco de pruebas test/tb]({{ '/development/test-lib/' | relative_url }}): el banco **Verilog** arma el programa y la referencia; **cocotb** arranca la CPU y hace los `assert`. Los dos ejemplos de esta página se probaron en una copia del repositorio y pasan.

## 1. Elige el nivel {#nivel}

Empieza por el nivel más pequeño que pueda detectar el fallo que te preocupa.

<figure class="figure">
<img src="{{ '/assets/img/test-niveles.svg' | relative_url }}" alt="Tabla de los diez niveles: unit-quark 29 pruebas, unit-regfile 6, unit-multidrop 22, unit-uart 11, unit-ram 4, integration-soc 13, integration-isa 46, functional 17, e2e 6 y acceptance 10, con su banco Verilog, módulo bajo prueba y oráculo.">
<figcaption>Figura 1. Los diez niveles de la suite (164 pruebas).</figcaption>
</figure>

| Quiero comprobar… | Nivel | Archivos |
|---|---|---|
| Una instrucción, un CSR, una interrupción, la FSM del Quark | `unit-quark` | `unit/tb_unit_quark.v`, `test_unit_quark.py` |
| Un módulo suelto (banco de registros, UART, controlador SPI, RAMs) | `unit-*` | `unit/test_unit_*.py` |
| Que el SoC completo arranca, lee la flash o usa la UART | `integration-soc` | `integration/tb_integration.v` |
| Que cada instrucción coincide con el ISS | `integration-isa` | `integration/tb_integration_isa.v` |
| Un programa pequeño con resultado conocido | `functional` | `functional/tb_functional.v` |
| Un firmware completo visto solo desde los pines | `e2e` | `e2e/tb_e2e.v` |
| Un requisito (REQ-xx) del proyecto | `acceptance` | `acceptance/tb_acceptance.v` |

## 2. Anatomía de una prueba {#anatomia}

Toda prueba de SoC tiene **dos mitades que se enlazan por el número `tc`**:

1. En el `tb_*.v` del nivel, una **tarea** que construye el programa y publica lo esperado, y una línea en el `case (tc)` de `bld` que la llama.
2. En el `test_*.py`, una **coroutine** `@cocotb.test()` que pide el escenario (`build(dut, tc)`), arranca la CPU y compara.

```text
test_f42 (Python)                      tb_functional.v (Verilog)
─────────────────                      ─────────────────────────
build(dut, 18)   ── tc = 18 ──────►   case (tc) … 18: t_f42;
boot / run_to_halt                     new_prog; emit…; end_prog;
check_exp         ◄── exp_idx/val ───  ex_reg(5, 42);
```

<figure class="figure">
<img src="{{ '/assets/img/test-arquitectura.svg' | relative_url }}" alt="Reparto entre cocotb y el banco Verilog femto_TB.">
<figcaption>Figura 2. Qué vive en cada lado y qué señales los comunican.</figcaption>
</figure>

<div class="callout aviso" markdown="1">
**Dos numeraciones distintas.** `tc` es el número que eliges en el `case` del `.v`. El prefijo `NN_` de los archivos de `results/` es el **orden de la prueba en el `.py`**. No tienen por qué coincidir.
</div>

## 3. Receta: una prueba funcional {#receta-soc}

Objetivo: comprobar que `7 + 35` deja `42` en `x5`. Es el ejemplo más pequeño y vale para `integration-soc`, `functional` y `acceptance`, que usan el mismo patrón.

**En `functional/tb_functional.v`**, una tarea y su entrada en el `case`:

```verilog
task t_f42; begin
    new_prog;                              // flash vacía, pc = 0
    emit_li(1, 7); emit_li(2, 35);         // x1 = 7, x2 = 35
    emit(rv_R(ADD, 5, 1, 2));              // add x5, x1, x2
    end_prog;                              // lazo de parada, publica halt_addr
    ex_reg(5, 42);                         // esperado: x5 = 42
end endtask

// dentro de task bld:   ...  17: t_f41;  18: t_f42;
```

**En `functional/test_functional.py`**:

```python
@cocotb.test()
async def test_f42_suma(dut):
    """7 + 35 en x5."""
    await run_prog(dut, 18, label="suma")
```

`run_prog` hace `build` + `boot` + `run_to_halt` + `check_exp`. Ejecútala sola:

```bash
make -C test functional T=f42
```

`T` es una expresión regular sobre el nombre de la prueba. Genera `results/standard/functional/NN_test_f42_suma.fst`, con las ondas de esa prueba.

<div class="callout nota" markdown="1">
Para varias variantes de la misma prueba, asigna `nsub = N` en la tarea y usa `sub` para elegir el caso: cocotb repite el ciclo completo por cada `sub` (`run_cases`).
</div>

### Esperar datos en la RAM o la flash

| Necesito… | Haz… |
|---|---|
| Un dato inicial en la SPI RAM | `ram_set_be(dir, valor)` (big-endian) antes de `end_prog` |
| Un dato en la flash | `flash_put(dir, byte)`; el programa suele ocupar desde 0 y los datos se dejan en `FLASH_DATA = 0x3000` |
| Comprobar una palabra de la RAM al final | `ex_ram(dir, valor)` |
| Pasar un número propio a cocotb | `ex_info(k, valor)` y léelo con `dut.info[k]` |

<div class="callout aviso" markdown="1">
La SPI RAM solo admite escrituras de palabra completa (DEF-S3, ver [Limitaciones]({{ '/development/limitaciones/' | relative_url }})). Un `sb` o `sh` a RAM no deja el resultado esperado, y por eso fallan hoy `isa_sb`, `isa_sh`, `f10`, `e06` y `req02`.
</div>

## 4. Receta: comprobar la salida por la UART {#uart}

Para niveles `e2e` y `acceptance` la prueba se ve solo desde los pines: el firmware imprime y cocotb lee lo que decodifica `umon`.

**En `e2e/tb_e2e.v`**, nueva rama del `case (tc)`:

```verilog
7: begin fw_prologue(1); fw_puts("Hola UN\n"); fw_wait_idle; end_prog; end
```

**En `e2e/test_e2e.py`**:

```python
@cocotb.test()
async def test_e07_hola(dut):
    await build(dut, 7)
    await boot(dut)
    await run_to_halt(dut, 200_000)
    assert uart_text(dut) == "Hola UN\n", uart_text(dut)
    assert uart_errors(dut) == 0
```

`uart_errors` cuenta los bits de parada incorrectos (`nerr` de `uart_mon`). Si el firmware no termina (por ejemplo, un eco), usa `run_until(dut, lambda: "texto" in uart_text(dut), max_ciclos, step=200)` en lugar de `run_to_halt`. Las rutinas `fw_*` están en la [referencia]({{ '/development/test-lib/#fw' | relative_url }}).

Para **enviar** bytes al SoC, usa `send_byte(dut, byte)` en cocotb (periodo de bit `UART_CPB = 217` ciclos).

## 5. Programas con el ensamblador y el ISS {#iss}

El ensamblador (`rvasm.vh`) es el mismo para todos los niveles. El ISS (`rviss.vh`) se usa en `integration-isa` y en `unit-quark` para obtener la referencia sin calcularla a mano:

```verilog
iss_load_from_pmem;                  // copia el programa emitido
iss_run(halt_addr, 100000);          // ejecuta hasta el lazo de parada
for (r = 0; r < 32; r = r + 1) ex_reg(r, iss_x[r]);   // esperado = estado del ISS
```

cocotb compara luego los 32 registros (y, según el nivel, la traza de PC y la memoria de datos). Los [programas aleatorios]({{ '/development/test-lib/#aleatorio' | relative_url }}) siguen exactamente este esquema con `random_vs_iss(semilla, rb, wb)`. Recuerda: el ISS **no modela interrupciones ni CSR**.

## 6. Pruebas unitarias {#unitarios}

Los niveles `unit-*` cambian el módulo raíz, y con él las señales que mueve cocotb:

| Nivel | Qué mueve cocotb | Cómo se comprueba |
|---|---|---|
| `unit-quark` | `clk`, `reset` (activo en bajo), `irq`; lee `halted`, `n_err` y `uut.regfile.u_sram.mem` | Buffer de resultados en `RES_BASE`; la tarea publica lo esperado con `addexp(v)` (`exp_a[]`) y cocotb lo lee con `check_results` |
| `unit-regfile`, `unit-uart`, `unit-ram` | Los pines del DUT directamente | `assert` sobre las salidas; `fst_dump` guarda las ondas |
| `unit-multidrop` | `flash_rstrb`, `ram_rd`, `ram_wr`, direcciones y datos | Dato leído y observaciones de `spi_bus_mon` |

En `unit-quark`, una prueba nueva es una tarea `t_*` que empieza con `tb_init`, termina con `prog_halt` y se registra en `bld`; el `.py` suele usar `run_tc(dut, tc, "etiqueta")`.

## 7. Interrupciones y CSR {#interrupciones}

El Quark implementa `mtvec`, `mstatus.MIE`, `mepc` y `mcause`. `ecall` y `ebreak` se comportan como `mret`. Las pruebas están en `unit-quark` y comparten la tarea `build_irq(ret_w, enable_mie, hnops)`:

- El **manejador** está en `0x1000`: incrementa `x20`, copia `mepc` en `x21` y `mcause` en `x22`, ejecuta `hnops` instrucciones `NOP` y termina con `ret_w` (`MRET`, `ECALL` o `EBREAK`).
- El **programa principal** fija `mtvec = 0x1000`, activa `MIE` si `enable_mie` (`csrrsi mstatus, 8`), suma 20 veces a `x5` y guarda `x5`, `x20`, `x21`, `x22`, `mcause` y `mepc` en el buffer de resultados.

Las variantes son una línea cada una:

```verilog
task t_irq_mret;   begin build_irq(MRET,   1, 0);  end endtask   // IRQ con MIE = 1
task t_irq_masked; begin build_irq(MRET,   0, 0);  end endtask   // MIE = 0: no debe saltar
task t_irq_nonest; begin build_irq(MRET,   1, 12); end endtask   // segunda IRQ durante el manejador
```

La prueba pulsa `irq` un ciclo en un instante concreto y comprueba el resultado:

```python
@cocotb.test()
async def test_irq_taken_mepc_mcause_mret(dut):
    await build(dut, 23)
    await run(dut, irq_at=[100])           # pulso de irq 100 ciclos tras el reset
    assert rd32(dut, RES_BASE) == 20                 # main completó
    assert rd32(dut, RES_BASE + 4) == 1              # el manejador corrió una vez
    assert rd32(dut, RES_BASE + 12) == 0x80000000    # mcause dentro del manejador
    assert rd32(dut, RES_BASE + 16) == 0             # mcause tras MRET
```

`irq_at` admite varios instantes (`irq_at=[100, 130]`) para probar la ausencia de anidamiento.

## 8. Registrar un nivel nuevo {#registrar}

Un archivo nuevo dentro de un nivel existente no necesita tocar el `Makefile`: solo el `.v` y el `.py`. Para un **nivel nuevo** (por ejemplo `functional2`):

1. Crea `functional2/tb_functional2.v` (con `module femto_TB; `include "soc_bench.vh"`) y `functional2/test_functional2.py`.
2. En `test/Makefile`:
   - añade el directorio a `PYTHONPATH`;
   - añade el objetivo a `.PHONY` y, si procede, al grupo (`unit`, `integration`) o a `all`;
   - define la regla con la macro `RUN`:

```makefile
functional2: ; $(call RUN,functional2,femto_TB,test_functional2,$(SOC_BASE) $(CURDIR)/functional2/tb_functional2.v,$(INC),functional2/test_functional2.py)
```

Los argumentos de `RUN` son: nombre del nivel, módulo raíz, módulo Python, fuentes Verilog, opciones de compilación y ruta del `.py`. Para un DUT suelto, el raíz es el propio módulo y se añade `$(DUMP)` con `-DTOP=<modulo> -s fst_dump`, como hace `unit-uart`.

**CI.** `.github/workflows/test.yaml` ejecuta solo `make acceptance JOBS=2` y publica la tabla con `report_cocotb.py`. Si quieres que otro nivel corra en cada *push*, añade un paso análogo.

## 9. Depuración {#depurar}

| Necesito… | Haz… |
|---|---|
| Ejecutar una sola prueba | `make <nivel> T=<regex>` |
| Ejecutar en paralelo | `JOBS=4` (cada prueba es una simulación independiente) |
| Ver el motivo de un fallo | La tabla de `make` ya lo muestra; el detalle está en `results/standard/<nivel>/NN_<prueba>.log` |
| Ver las ondas | `make wave F=results/standard/<nivel>/NN_<prueba>.fst` (abre GTKWave con `test_femto.gtkw`) |
| Resumen de todos los niveles | `make report` (escribe `results/standard/summary.txt`) |
| Limpiar | `make clean` (borra `sim_build/` y `results/`) |

En las ondas, la jerarquía es `femto_TB.uut`; `halt_addr` y `exp_*` están en `femto_TB`. Las ondas se guardan **por prueba**, así que no hay que filtrar una simulación larga.

<figure class="figure">
<img src="{{ '/assets/img/test-make-flujo.svg' | relative_url }}" alt="Flujo de make: objetivo, macro RUN, Makefile.sim, run_cocotb_level.sh, una simulación por prueba con vvp, y report_cocotb.py.">
<figcaption>Figura 3. De <code>make &lt;nivel&gt;</code> a la tabla de resultados.</figcaption>
</figure>

## 10. Errores frecuentes {#errores}

- **Olvidar el `tc` en el `case`.** El banco no arma nada y la CPU ejecuta una flash vacía: la prueba termina en *timeout*.
- **Orden de `rv_S`.** Es `rv_S(op, rs2, rs1, imm)`: primero el registro que se guarda.
- **Saltos con `pc` equivocado.** El desplazamiento de `rv_B` y `rv_JAL` es relativo a la instrucción: usa `destino - pc` en el momento de emitir, o `patch` para saltos hacia adelante.
- **Olvidar `end_prog`.** Sin lazo de parada, `halt_addr` no se publica y `run_to_halt` nunca termina.
- **Comparar contra el propio RTL.** Calcula lo esperado con `ref_alu`, `ref_br`, literales o el ISS; nunca leyendo la salida del DUT.
- **Escribir bytes o medias palabras en la SPI RAM.** No funcionan hoy (DEF-S3): cualquier prueba que haga `sb`/`sh` a RAM, o que lea de vuelta lo que escribió así, fallará aunque la prueba esté bien.
- **`make native`.** Apunta a un `Makefile.native` que no existe en el repositorio.
