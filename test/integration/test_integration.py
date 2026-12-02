# SPDX-License-Identifier: Apache-2.0
"""
PRUEBAS DE INTEGRACIÓN  (femto completo: CPU + decodificador + MappedSPIMultidrop + UART + flash/RAM/UART en el banco Verilog)

Verifican las INTERFACES entre bloques: CPU <-> decodificador <-> {SPI Flash, SPI RAM, UART}.
El programa de cada prueba lo arma el banco Verilog (integration/tb_integration.v, `tc` = nº de prueba); aquí cocotb
arranca la CPU, observa señales internas (mem_address, cs, rstrb, wmask, busy), pines y modelos, lee registros y hace los assert.
Cada prueba guarda su propio .fst (jerarquía femto_TB.uut compatible con test_femto.gtkw).
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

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


class BusMonitor:
    """Registra cada acceso de la CPU: (tipo, dirección, cs[6:0], wmask, ciclo)."""

    def __init__(self, dut):
        self.dut, self.events, self.cycle = dut, [], 0

    async def run(self):
        d = self.dut.uut
        while True:
            await FallingEdge(self.dut.clk)
            self.cycle += 1
            if not geti(self.dut.resetn, 0):
                continue
            rs, wm = geti(d.mem_rstrb, 0), geti(d.mem_wmask, 0)
            if rs or wm:
                self.events.append(dict(kind="W" if wm else "R", addr=geti(d.mem_address), cs=geti(d.cs),
                                        wmask=wm, cyc=self.cycle, state=geti(d.CPU.state)))


def data_accesses(mon):
    """Accesos que no son búsqueda de instrucción (state != FETCH)."""
    return [e for e in mon.events if e["state"] != 1]


@cocotb.test()
async def test_i01_first_fetch_comes_from_flash_at_reset_address(dut):
    """Tras reset la CPU pide la dirección 0 y el decodificador selecciona la flash (cs[0])."""
    await build(dut, 1)
    mon = BusMonitor(dut); cocotb.start_soon(mon.run())
    await boot(dut)
    await run_to_halt(dut, 20000)
    f = mon.events[0]
    assert f["addr"] == 0 and f["cs"] == 0b0000001, f"primer acceso: addr=0x{f['addr']:x} cs={f['cs']:07b}"
    assert flash_tx(dut)[0]["cmd"] == 0xEB
    check_exp(dut)


@cocotb.test()
async def test_i00_first_instruction_after_reset_is_executed(dut):
    """La instrucción de la dirección 0 debe ejecutarse (RV32: PC de reset = RESET_ADDR)."""
    await build(dut, 2)
    await boot(dut)
    await run_to_halt(dut, 60000)
    assert reg(dut, 6) == 22
    assert reg(dut, 5) == 11, (f"x5=0x{reg(dut, 5):x}: la instrucción de la dirección 0 NO se ejecutó "
                               f"(el 1er rstrb llega con la flash aún en START)")


@cocotb.test()
async def test_i02_instruction_stream_integrity(dut):
    """40 instrucciones consecutivas leídas de la flash se ejecutan en orden y producen el resultado esperado."""
    await build(dut, 3)
    await boot(dut)
    await run_to_halt(dut, 60000)
    check_exp(dut, "x5/x6")
    n = int(dut.info[0].value)
    pcs = [t["addr"] for t in flash_tx(dut)[:n - 1]]          # la última transacción (halt) sigue en curso
    assert pcs == [4 * i for i in range(len(pcs))] and len(pcs) == n - 1, "secuencia de direcciones pedidas a la flash incorrecta"


@cocotb.test()
async def test_i03_address_decoder_map(dut):
    """Mapa: 0x0000_xxxx flash | 0x0001_xxxx SPI RAM | 0x0002_xxxx mini RAM | 0x0003_xxxx RAM de pila | 0x0040_xxxx UART | otras -> flash (alias)."""
    await build(dut, 4)
    mon = BusMonitor(dut); cocotb.start_soon(mon.run())
    await boot(dut)
    await run_to_halt(dut, 400000)
    acc = {e["addr"]: e["cs"] for e in data_accesses(mon)}
    exp = {0x1000: 0b0000001, 0x10000: 0b1000000, 0x400010: 0b0100000, 0x20000: 0b0000010}
    assert acc.get(0x400010) == 0b0100000, "0x01400010 debería alias a la UART (mem_address es de 24 bits)"
    bad = {hex(a): f"{acc.get(a, 0):07b}!={c:07b}" for a, c in exp.items() if acc.get(a) != c}
    assert not bad, f"decodificación incorrecta: {bad}"


@cocotb.test()
async def test_i04_cpu_spiram_word_roundtrip(dut):
    """sw/lw a 0x10000 (SPI RAM): la RAM externa recibe la palabra y la CPU la lee de vuelta."""
    await build(dut, 5)
    await boot(dut)
    await run_to_halt(dut, 600000)
    check_exp(dut, "SPI RAM / lw")


@cocotb.test()
async def test_i05_cpu_spiram_full_32bit_words(dut):
    """sw/lw de palabras de 32 bits con el bit 31 en 1 (p. ej. enteros negativos): deben volver intactas."""
    await build(dut, 6)
    await boot(dut)
    await run_to_halt(dut, 600000)
    check_exp(dut, "bit 31 corrupto en lecturas de SPI RAM")


@cocotb.test()
async def test_i06_cpu_spiram_byte_halfword_access(dut):
    """sb/sh y lb/lbu/lh/lhu sobre SPI RAM deben respetar el carril de byte (wmask) y el desplazamiento."""
    await build(dut, 7)
    await boot(dut)
    await run_to_halt(dut, 900000)
    # RAM guarda palabras big-endian (MSB primero) y la CPU es little-endian: sb en +1 modifica el byte de bits [15:8]
    got = reg(dut, 13)
    assert got == 0x1122AA44, (f"tras sb @+1: lw=0x{got:08x} esperado 0x1122aa44; "
                               f"lbu@+2=0x{reg(dut, 14):02x} (esp 0x22) lhu@+2=0x{reg(dut, 15):04x} (esp 0x1122)")


@cocotb.test()
async def test_i07_busy_handshake_stalls_cpu(dut):
    """La CPU debe quedar detenida mientras rbusy: un acceso a SPI RAM tarda >600 ciclos y el UART casi nada."""
    await build(dut, 8)
    mon = BusMonitor(dut); cocotb.start_soon(mon.run())
    await boot(dut)
    await run_to_halt(dut, 300000)
    w = [e for e in mon.events if e["kind"] == "W"]
    assert len(w) >= 2
    ram_w, uart_w = w[0], w[1]
    dt = uart_w["cyc"] - ram_w["cyc"]
    dut._log.info(f"ciclos entre sw->RAM y sw->UART = {dt} (incluye fetch de 2 instrucciones)")
    assert dt > 600, "la CPU no esperó a wbusy de la SPI RAM"
    assert ram_w["cs"] == 0b1000000 and uart_w["cs"] == 0b0100000


@cocotb.test()
async def test_i08_uart_write_path(dut):
    """sw a UART_DATA + UART_CTRL(tx_wr) produce el byte en el pin TXD."""
    await build(dut, 9)
    await boot(dut)
    await run_to_halt(dut, 60000)
    await run_cycles(dut, 3000)
    assert uart_text(dut) == "Z", f"UART recibió {uart_text(dut)!r}"


@cocotb.test()
async def test_i09_uart_status_read_path(dut):
    """lw del registro de estado devuelve tx_busy (bit 9) mientras transmite y 0 después."""
    await build(dut, 10)
    await boot(dut)
    await run_to_halt(dut, 100000)
    assert reg(dut, 7) & 0x200, f"tx_busy no visto: 0x{reg(dut, 7):x}"
    assert reg(dut, 9) == 0, f"estado tras TX = 0x{reg(dut, 9):x}"


@cocotb.test()
async def test_i10_no_crosstalk_between_flash_and_ram(dut):
    """Mientras la CPU accede a la SPI RAM, la flash no tiene CS activo (y viceversa)."""
    await build(dut, 11)
    await boot(dut)
    both, flash_act, ram_act = [], [], []

    async def watch():                    # CS_N flash / CS_N RAM del bus multi-drop (pines del SoC)
        while True:
            await FallingEdge(dut.clk)
            cs_f, cs_r = geti(dut.cs_f_n, 1) == 0, geti(dut.cs_r_n, 1) == 0
            if cs_f and cs_r:
                both.append(cocotb.utils.get_sim_time("ns"))
            flash_act.append(cs_f)
            ram_act.append(cs_r)
    cocotb.start_soon(watch())
    await run_to_halt(dut, 600000)
    assert not both, f"CS_N de flash y RAM simultáneamente bajos en {len(both)} muestras"
    assert any(flash_act) and any(ram_act), "el test no vio actividad en ambos CS_N (pines mal leídos)"
    assert len(ram_tx(dut)) >= 2


@cocotb.test()
async def test_i11_store_to_flash_space_is_ignored(dut):
    """Una escritura al espacio de la flash no genera tráfico SPI de escritura ni bloquea la CPU."""
    await build(dut, 12)
    await boot(dut)
    await run_to_halt(dut, 200000)
    check_exp(dut)
    assert all(t["cmd"] == 0xEB for t in flash_tx(dut)), "la flash recibió un comando distinto de Fast Read Quad I/O (0xEB)"
    assert not ram_tx(dut)


@cocotb.test()
async def test_i12_unmapped_addresses_alias_to_flash(dut):
    """INFORMATIVO: una lectura fuera del mapa (0x0050_0000) devuelve datos de la flash (alias, bits [21:2])."""
    await build(dut, 13)             # el banco deja datos distintos en la flash en 0x100000 (alias de 0x500000 & 0x3FFFFF)
    await boot(dut)
    await run_to_halt(dut, 200000)
    assert reg(dut, 5) == reg(dut, 6) == 0xC0FFEE11, f"x5=0x{reg(dut, 5):x} x6=0x{reg(dut, 6):x}"
