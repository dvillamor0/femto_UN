# SPDX-License-Identifier: Apache-2.0
"""
PRUEBAS FUNCIONALES  (femto completo: banco Verilog femto_TB + cocotb)

Cada prueba ejecuta un programa RV32I desde la SPI Flash y comprueba una FUNCIÓN del sistema contra un resultado de
referencia independiente.  El programa y la referencia (ALU, saltos, literales) los arma el banco Verilog
(functional/tb_functional.v: `tc` = nº de prueba, `sub` = caso); cocotb arranca la CPU, lee el estado final (registros), la RAM
externa y los pines (TXD / RXD / LEDS) y hace los assert.  Cada prueba guarda su propio .fst.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Edge, FallingEdge, Timer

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
            dut.uut.CPU.regfile.u_sram.mem[i].value = rng.getrandbits(32)
    await ClockCycles(dut.clk, hold)
    await FallingEdge(dut.clk)
    dut.resetn.value = 1


def reg(dut, i):
    if i == 0:
        return 0
    s = str(dut.uut.CPU.regfile.u_sram.mem[i].value)[-32:]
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

MAXC = 600000


async def run_prog(dut, tc, sub=0, max_cycles=MAXC, seed=1, label=""):
    """Arma el escenario, arranca (registros basura) y compara registros/RAM esperados."""
    await build(dut, tc, sub)
    await boot(dut, seed=seed)
    await run_to_halt(dut, max_cycles)
    check_exp(dut, label)


async def run_cases(dut, tc, label, max_cycles=MAXC):
    """Pruebas con varios programas (`sub`): el banco publica nsub tras armar el primero."""
    await build(dut, tc, 0)
    n = int(dut.nsub.value)
    for sub in range(n):
        await build(dut, tc, sub)
        await boot(dut)
        await run_to_halt(dut, max_cycles)
        check_exp(dut, f"{label} caso {sub}")


@cocotb.test()
async def test_f01_alu_register_ops(dut):
    """10 operaciones registro-registro con 3 pares de operandos límite."""
    await run_cases(dut, 1, "ALU reg-reg")


@cocotb.test()
async def test_f02_alu_immediate_ops(dut):
    """6 operaciones con inmediato de 12 bits con signo extendido (4 pares)."""
    await run_cases(dut, 2, "ALU imm")


@cocotb.test()
async def test_f03_shifts_all_forms(dut):
    """SLL/SRL/SRA por registro y SLLI/SRLI/SRAI por inmediato con varios desplazamientos."""
    await run_prog(dut, 3, label="desplazamientos")


@cocotb.test()
async def test_f04_branches_taken_and_not_taken(dut):
    """BEQ/BNE/BLT/BGE/BLTU/BGEU tomados y no tomados (x = 1 si se toma)."""
    await run_prog(dut, 4, label="branches")


@cocotb.test()
async def test_f05_jal_jalr_call_return(dut):
    """JAL/JALR: llamada y retorno, bucle de suma 10+9+...+1, JALR con destino impar (bit 0 forzado a 0)."""
    await run_prog(dut, 5, label="jal/jalr")
    assert reg(dut, 9) != 0x7AD, "JALR a destino impar ejecutó la instrucción saltada"


@cocotb.test()
async def test_f06_lui_auipc(dut):
    """LUI y AUIPC (PC truncado a 24 bits)."""
    await run_prog(dut, 6, label="lui/auipc")


@cocotb.test()
async def test_f07_loads_from_flash_all_widths(dut):
    """lb/lbu/lh/lhu/lw de datos constantes en la flash, con signo y todos los desplazamientos."""
    await run_prog(dut, 7, label="loads")


@cocotb.test()
async def test_f08_stack_recursion_in_spiram(dut):
    """Factorial recursivo (fact(6)=720) con la pila en la SPI RAM."""
    await run_prog(dut, 8, max_cycles=3_000_000, label="fact(6)")


@cocotb.test()
async def test_f09_ram_word_store_load_32bit(dut):
    """sw/lw de palabras de 32 bits (incluye bit 31 = 1) en la SPI RAM."""
    await run_prog(dut, 9, max_cycles=3_000_000, label="sw/lw RAM")


@cocotb.test()
async def test_f10_ram_subword_store_load(dut):
    """sb/sh sobre la SPI RAM (carril de byte según mem_wmask) y lectura de vuelta."""
    await run_prog(dut, 10, max_cycles=3_000_000, label="sb/sh RAM (DEF-S3: la SPI RAM ignora wmask)")


@cocotb.test()
async def test_f11_uart_transmit_char(dut):
    """Un programa que escribe 'A' en la UART produce exactamente ese byte por TXD, sin errores de trama."""
    await build(dut, 11)
    await boot(dut)
    await run_to_halt(dut, 100000)
    await run_cycles(dut, 4000)
    assert uart_text(dut) == "A" and not uart_errors(dut), f"{uart_text(dut)!r} errores={uart_errors(dut)}"


@cocotb.test()
async def test_f12_uart_receive_byte(dut):
    """Un byte enviado por RXD (217 ciclos/bit) se lee por polling y se devuelve en x10."""
    await build(dut, 12)
    await boot(dut)
    await run_cycles(dut, 3000)
    for b in [0] + [(0xC5 >> i) & 1 for i in range(8)] + [1]:
        dut.RXD.value = b
        await run_cycles(dut, UART_CPB)
    await run_to_halt(dut, 400000)
    assert reg(dut, 10) == 0xC5, f"x10=0x{reg(dut, 10):x}"


@cocotb.test()
async def test_f13_led_control(dut):
    """El bit 2 del registro de control UART gobierna el pin LEDS."""
    await build(dut, 13)
    events = []

    async def watch():
        while True:
            await Edge(dut.LEDS)
            events.append(geti(dut.LEDS))
    await boot(dut)
    cocotb.start_soon(watch())
    await run_to_halt(dut, 100000)
    await run_cycles(dut, 50)
    vals = [v for v in events if v in (0, 1)]
    assert vals[-4:] == [1, 0, 1, 0] or vals.count(1) >= 2, f"eventos LED: {events}"


@cocotb.test()
async def test_f14_rdcycle_monotonic_and_latency(dut):
    """RDCYCLE crece con el tiempo; 10 instrucciones ALU entre dos lecturas cuestan ~114 ciclos c/u (28 pulsos de SCK x 4 ciclos + CPU)."""
    await build(dut, 14)
    await boot(dut)
    await run_to_halt(dut, 200000)
    d = (reg(dut, 6) - reg(dut, 5)) & 0xFFFFFFFF
    per = d / 11
    dut._log.info(f"Δcycles = {d}  ->  {per:.1f} ciclos/instrucción (fetch SPI flash)")
    assert 108 <= per <= 125, f"{per:.1f} ciclos/instrucción fuera del rango esperado"


@cocotb.test()
async def test_f15_power_up_state_is_not_zero(dut):
    """Los registros arrancan con valores indeterminados: el firmware DEBE inicializarlos (crt0)."""
    vals = []
    await build(dut, 15)
    for seed in (11, 12):
        await boot(dut, seed=seed)
        await run_to_halt(dut, 60000)
        vals.append(reg(dut, 20))
        dut.resetn.value = 0
        await run_cycles(dut, 4)
    assert vals[0] != vals[1], "registros iguales en 2 arranques: no se está modelando el estado indeterminado"


@cocotb.test()
async def test_f40_miniram_word_and_subword(dut):
    """Mini RAM (0x20000): sw/lw, sb/sh y lectura fuera de los 128 B (debe dar 0)."""
    await run_prog(dut, 16, max_cycles=3_000_000, label="mini RAM")


@cocotb.test()
async def test_f41_stackram_push_pop(dut):
    """RAM de pila (0x30000..0x3007F): sp en el tope, sw/lw con addi sp, y no toca la SPI RAM."""
    await run_prog(dut, 17, max_cycles=3_000_000, label="RAM de pila")
