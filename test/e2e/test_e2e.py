# SPDX-License-Identifier: Apache-2.0
"""
PRUEBAS END-TO-END  (el chip visto sólo por sus PINES)
El banco de pruebas se comporta como la placa: cocotb aplica clk/resetn, cablea RXD y observa TXD y LEDS; la flash, la SPI RAM y
el receptor UART son modelos Verilog nativos (banco femto_TB, e2e/tb_e2e.v arma el firmware). No se lee ningún registro interno:
sólo lo que vería un usuario con un analizador lógico o una terminal serie.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Edge, FallingEdge, Timer
from cocotb.utils import get_sim_time

# --------------------------------------------------------------------------
# cocotb: reloj, reset, pines, lectura de registros / modelos y assert.  El programa, la flash, la SPI RAM, la UART y las
# expectativas viven en el banco Verilog (tb/soc_bench.vh); aqui solo se usa `dut`.
# --------------------------------------------------------------------------
CLK_NS = 40                       # 25 MHz
UART_CPB = 217                    # src/uart.v: (25e6 + 115200/2) // 115200
_clk = [None]


def geti(sig, default=None):
    try:
        return int(sig.value)
    except (ValueError, TypeError):
        return default


async def build(dut, tc, sub=0):
    """El banco Verilog arma el escenario `tc`/`sub`: programa en la flash + expectativas (halt_addr, exp_*, ram_*, info)."""
    dut.tc.value, dut.sub.value = tc, sub
    await Timer(1, "ns")
    dut.build.value = 1
    await Timer(1, "ns")
    dut.build.value = 0
    await Timer(1, "ns")


async def boot(dut, seed=1, hold=12, clk_ns=CLK_NS, rand_regs=True):
    """Reloj + reset: el silicio arranca con registros basura (se escriben en la SRAM del banco de registros)."""
    if _clk[0] is None or _clk[0].done():
        _clk[0] = cocotb.start_soon(Clock(dut.clk, clk_ns, unit="ns").start())
    dut.irq.value, dut.RXD.value, dut.resetn.value = 0, 1, 0
    rng = random.Random(seed)
    if rand_regs:
        for i in range(32):
            dut.uut.CPU.regfile.mem[i].value = rng.getrandbits(32)
    await ClockCycles(dut.clk, hold)
    await FallingEdge(dut.clk)
    dut.resetn.value = 1


def reg(dut, i):
    if i == 0:
        return 0
    s = str(dut.uut.CPU.regfile.mem[i].value)[-32:]
    return int(s, 2) if set(s) <= {"0", "1"} else None


def pc(dut):
    return geti(dut.uut.CPU.PC)


def state(dut):
    return geti(dut.uut.CPU.state)


async def run_cycles(dut, n):
    await ClockCycles(dut.clk, n)


async def run_until(dut, cond, max_cycles, step=8):
    """Avanza hasta que cond() sea cierto. Devuelve nº de ciclos usados o None si hay timeout."""
    used = 0
    while used < max_cycles:
        if cond():
            return used
        await ClockCycles(dut.clk, step)
        used += step
    return used if cond() else None


async def run_to_halt(dut, max_cycles, settle=40):
    """La CPU debe estar BUSCANDO/EJECUTANDO la instrucción de halt (PC se actualiza en EXECUTE: se exige state FETCH/WAIT_INSTR/READ_REGS)."""
    h = int(dut.halt_addr.value)
    used = await run_until(dut, lambda: pc(dut) == h and state(dut) in (1, 2, 4), max_cycles, step=4)
    assert used is not None, f"timeout: PC={pc(dut)} no alcanzó el halt 0x{h:x} en {max_cycles} ciclos"
    await ClockCycles(dut.clk, settle)
    return used


def uart_bytes(dut):
    return [int(dut.umon.bytes[i].value) for i in range(min(int(dut.umon.n.value), 4096))]


def uart_text(dut):
    return bytes(uart_bytes(dut)).decode("latin1")


def uart_errors(dut):
    return int(dut.umon.nerr.value)


def flash_tx(dut):
    sm = dut.smon
    return [dict(cmd=int(sm.fl_cmd[i].value), addr=int(sm.fl_addr[i].value), mode=int(sm.fl_mode[i].value), n=int(sm.fl_nrise[i].value))
            for i in range(int(sm.nf.value))]


def ram_tx(dut):
    sm = dut.smon
    return [dict(cmd=int(sm.rm_cmd[i].value), addr=int(sm.rm_addr[i].value), n=int(sm.rm_nrise[i].value), wdata=int(sm.rm_wdata[i].value))
            for i in range(int(sm.nr.value))]


def ram_word(dut, a):
    """Palabra big-endian de la SPI RAM (modelo Verilog ram0)."""
    return int.from_bytes(bytes(int(dut.ram0.mem[a + k].value) for k in range(4)), "big")


def check_exp(dut, label=""):
    """Compara los registros esperados que publicó el banco Verilog (exp_idx/exp_val) y las palabras de RAM (ram_a/ram_v)."""
    bad = []
    for k in range(int(dut.exp_n.value)):
        i, want = int(dut.exp_idx[k].value), int(dut.exp_val[k].value)
        got = reg(dut, i)
        if got != want:
            bad.append(f"x{i}=0x{(got or 0):08x} esp 0x{want:08x}")
    for k in range(int(dut.ram_n.value)):
        a, want = int(dut.ram_a[k].value), int(dut.ram_v[k].value)
        got = ram_word(dut, a)
        if got != want:
            bad.append(f"RAM[0x{a:x}]=0x{got:08x} esp 0x{want:08x}")
    assert not bad, f"{label}: {len(bad)} incorrectos: " + "; ".join(bad[:6])

ISA_GROUPS = ["ALU reg-reg", "ALU inmediato", "Desplazamientos", "Branches", "JAL/JALR", "LUI/AUIPC", "Loads (flash)",
              "SW/LW (SPI/mini/pila)", "SB/SH (miniram)", "LB/LH/LBU/LHU (miniram)"]


async def reset_pulse(dut, n=12):
    await FallingEdge(dut.clk)
    dut.resetn.value = 0
    await ClockCycles(dut.clk, n)
    await FallingEdge(dut.clk)
    dut.resetn.value = 1


async def send_byte(dut, byte, cpb=UART_CPB):
    for b in [0] + [(byte >> i) & 1 for i in range(8)] + [1]:
        dut.RXD.value = b
        await run_cycles(dut, cpb)


@cocotb.test()
async def test_e01_hello_world(dut):
    """Arranca desde la flash e imprime un saludo por la UART."""
    await build(dut, 1)
    await boot(dut)
    used = await run_until(dut, lambda: "Hello, RISC-V!\n" in uart_text(dut), 400000, step=200)
    assert used is not None, f"salida UART incompleta: {uart_text(dut)!r}"
    assert not uart_errors(dut)


@cocotb.test()
async def test_e02_compute_and_print_fibonacci(dut):
    """fib(10) = 55 = 0x37 calculado en el chip e impreso como 'FIB=37'."""
    await build(dut, 2)
    await boot(dut)
    used = await run_until(dut, lambda: "FIB=37\n" in uart_text(dut), 500000, step=200)
    assert used is not None, f"UART: {uart_text(dut)!r}"


@cocotb.test()
async def test_e03_uart_echo(dut):
    """Eco: cada byte recibido por RXD se retransmite por TXD."""
    await build(dut, 3)
    await boot(dut)
    await run_cycles(dut, 3000)
    for byte in b"Hi!":
        await send_byte(dut, byte)
        await run_cycles(dut, 12000)                                    # hueco entre caracteres
    assert uart_text(dut) == "Hi!", f"eco = {uart_text(dut)!r}"


@cocotb.test()
async def test_e04_led_blink(dut):
    """El firmware hace parpadear el LED 3 veces; en el pin se ven 3 pulsos."""
    await build(dut, 4)
    ev = []

    async def watch():
        last = None
        while True:
            await Edge(dut.LEDS)
            v = geti(dut.LEDS)
            if v != last:
                ev.append((get_sim_time("ns"), v))
                last = v
    await boot(dut)
    cocotb.start_soon(watch())
    await run_cycles(dut, 60000)
    ups = [t for t, v in ev if v == 1]
    assert len(ups) == 3, f"pulsos de LED = {len(ups)}  eventos={ev}"


@cocotb.test()
async def test_e05_reset_restarts_program(dut):
    """Un reset a mitad de ejecución reinicia el firmware: el banner aparece dos veces."""
    await build(dut, 5)
    await boot(dut)
    assert await run_until(dut, lambda: "BOOT\n" in uart_text(dut), 200000, step=200) is not None
    await run_cycles(dut, 3000)
    n0 = uart_text(dut).count("BOOT")
    await reset_pulse(dut)
    await run_cycles(dut, 120000)
    assert uart_text(dut).count("BOOT") == n0 + 1, f"{uart_text(dut)!r}"


@cocotb.test()
async def test_e06_isa_selftest(dut):
    """Firmware autocomprobable con las instrucciones RV32I del núcleo: imprime 'ISA ' + 10 letras P/F."""
    await build(dut, 6)
    await boot(dut)
    used = await run_until(dut, lambda: uart_text(dut).count("\n") >= 1, 2_500_000, step=200)
    assert used is not None, f"autotest sin respuesta: {uart_text(dut)!r}"
    line = uart_text(dut).strip()
    dut._log.info("salida del autotest: " + line)
    assert line.startswith("ISA ") and len(line) == 14, f"formato inesperado: {line!r}"
    bad = [ISA_GROUPS[i] for i, c in enumerate(line[4:]) if c != "P"]
    assert not bad, "grupos de instrucciones con FALLO: " + ", ".join(bad)
