---
title: "Simulación y firmware"
permalink: /user/simulacion/
lead: "Cómo ejecutar la suite de verificación, cómo está construida una prueba y cómo compilar un programa en C para la flash."
---

## Preparar el entorno {#entorno}

Desde la raíz del repositorio:

```bash
sudo apt-get install iverilog          # Icarus Verilog 12 o superior
python3 -m venv .venv && . .venv/bin/activate
pip install -r test/requirements.txt   # cocotb 2.0.0 y pytest
make version                           # confirma iverilog y vvp
```

GTKWave es opcional (solo para ver formas de onda). El `Makefile` de la raíz delega en `test/`, de modo que `make acceptance` y `make -C test acceptance` son equivalentes.

## Ejecutar las pruebas {#ejecutar}

```bash
cd test
make acceptance        # lo predeterminado, y lo que corre el CI (10 pruebas)
make unit              # unit-quark, unit-regfile, unit-multidrop, unit-uart y unit-ram (72)
make integration       # integration-soc (13) e integration-isa (46)
make functional        # 17 programas RV32I sobre el SoC
make e2e               # 6 pruebas con firmware real
make all               # todos los niveles y, al final, la tabla resumen
make report            # tabla resumen desde results/<perfil>/
make clean             # borra sim_build, __pycache__ y results
```

Son **164 pruebas en 10 niveles**. Cada prueba corre en su propia simulación y deja un `.xml`, un `.log` y un `.fst` en `results/standard/<nivel>/`. Opciones útiles:

| Opción | Efecto |
|---|---|
| `T=<regex>` | Ejecuta solo las pruebas cuyo nombre case con la expresión: `make acceptance T=req05` |
| `JOBS=N` | Paraleliza las pruebas de un nivel: `make acceptance JOBS=4` |
| `make wave F=<archivo>.fst` | Abre GTKWave con la configuración `test_femto.gtkw` |

El número `NN_` que lleva cada archivo de resultados es el orden de la prueba dentro del `.py`; no es el número de programa del banco Verilog.

<div class="callout aviso" markdown="1">
`make` no se detiene en el primer nivel que falla solo si usas `make -k`; sin esa opción, el primer nivel con fallos interrumpe los siguientes. En la última ejecución completa pasaron **157 de 164** pruebas; los siete fallos conocidos están en [Verificación]({{ '/development/verificacion/' | relative_url }}).
</div>

## Cómo está construida una prueba {#anatomia}

Cada nivel tiene un banco Verilog (`tb_*.v`) y un módulo cocotb (`test_*.py`). El reparto de trabajo es este:

- **cocotb** maneja el reloj, el *reset*, `RXD` y las interrupciones, lee registros y señales internas, y hace todos los `assert`.
- **El banco Verilog** (`test/tb/`) contiene los modelos de flash QSPI y de RAM SPI, el monitor de UART, el observador del bus y un ensamblador RV32I escrito en Verilog (`rvasm.vh`) con un simulador de referencia (`rviss.vh`).

El protocolo entre ambos es sencillo: cocotb escribe el número de prueba `tc` (y `sub`) y pulsa `build`; el banco construye el programa en la memoria del modelo de flash y publica la dirección de parada, los valores esperados de registros y de RAM y una tabla de información. Después cocotb suelta el *reset* y comprueba.
La referencia completa está en [Banco de pruebas test/tb]({{ '/development/test-lib/' | relative_url }}) y la receta para añadir una prueba, en [Cómo crear tests]({{ '/development/crear-tests/' | relative_url }}).

Una prueba de extremo a extremo completa es así de corta (en el banco, el caso `7` construye el programa; en Python, la prueba lo ejecuta):

```verilog
7: begin fw_prologue(1); fw_puts("Hola UN\n"); fw_wait_idle; end_prog; end
```

El simulador de referencia trata las instrucciones SYSTEM como no-ops y no modela CSR ni interrupciones. `ECALL` y `EBREAK` se ejecutan como `MRET`, igual que en el RTL.

<div class="callout nota" markdown="1">
La UART del diseño usa **217 ciclos por bit** a 25 MHz, y todo el banco de pruebas (monitor `uart_mon` y emisores cocotb) usa ese mismo valor. Detalle en [UART]({{ '/development/uart/' | relative_url }}#pruebas).
</div>

## Compilar firmware en C {#firmware}

```bash
cd test/firmware
make            # hello.elf → hello.bin (imagen de flash para la dirección 0; chip real, pila en la SPI RAM)
make RAMS=4     # variante con mini RAM y RAM de pila (FPGA y pruebas con FEMTO_MINI_STACK)
make dis        # desensamblado con objdump
make map        # tamaño por región y símbolos
make clean
```

Los archivos clave:

| Archivo | Papel |
|---|---|
| `crt0_spiram.S` | Arranque del chip (`RAMS=1`, por defecto): un `nop` sacrificial en la dirección 0, pone a cero `x1` y `x3`–`x31`, fija `sp = 0x1FFF0` en la SPI RAM y llama a `main` |
| `crt0.S` | Arranque de la variante `RAMS=4` (con mini RAM y RAM de pila) |
| `link_spiram.ld` / `link.ld` | `.text` y `.rodata` en una flash de 64 KiB desde `0x0`; **descartan** `.data`, `.bss`, `.sdata` y `.sbss` |
| `hello.c` | Ejemplo: texto por UART, Fibonacci, tabla en RAM, primos y LED |
| `Makefile` | `-march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib`, enlazado con `-lgcc` |

Que `link.ld` descarte `.data` y `.bss` significa que **no hay variables globales inicializadas ni con valor cero**: el estado debe vivir en registros, en la pila
o en direcciones de RAM que tú manejes explícitamente.

### Un programa mínimo {#programa-minimo}

```c
#include <stdint.h>
#define UART_DATA (*(volatile uint32_t *)0x400008)
#define UART_CTRL (*(volatile uint32_t *)0x400010)

static void putc_(char c) {
    while (UART_CTRL & 0x200) ;     /* espera a que tx_busy (bit 9) baje */
    UART_DATA = (uint32_t)c;
    UART_CTRL = 0x8;                /* tx_wr = 1 */
    UART_CTRL = 0x0;                /* hay que bajarlo: es un nivel, no un pulso */
}

int main(void) {
    for (const char *s = "hola\n"; *s; s++) putc_(*s);
    UART_CTRL = 0x4;                /* enciende el LED */
    for (;;) ;
}
```

Para probarlo, sustituye el cuerpo de `main` en `hello.c` (o añade tu `.c` a la regla de `hello.elf` en el `Makefile`) y ejecuta `make`.

<div class="callout nota" markdown="1">
Escribir `UART_CTRL = 0x0` apaga también el LED, porque comparten registro. Si quieres que el LED siga encendido mientras transmites, usa `0xC` y luego `0x4`.
</div>

### Salida esperada de `hello.c` {#salida-esperada}

```text
C on femto_UN
fib(10)=37
ram31sum=011D
primes<50=0F
```

Es la salida documentada en el informe de verificación; el LED queda encendido al terminar. Los valores están en hexadecimal: `0x37` es 55, `0x011D` es 285 y `0x0F` es 15.

## Interpretar los resultados {#resultados}

```bash
make report                                     # tabla por nivel
grep -l "<failure" results/standard/*/*.xml     # archivos de pruebas fallidas
cat results/standard/summary.txt               # resumen escrito por make report
```

En la página de [Verificación]({{ '/development/verificacion/' | relative_url }}) están las cifras medidas, los requisitos de aceptación y los problemas conocidos
de la propia infraestructura de pruebas.
