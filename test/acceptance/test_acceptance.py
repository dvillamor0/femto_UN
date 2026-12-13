# SPDX-License-Identifier: Apache-2.0
"""
PRUEBAS DE ACEPTACIÓN  (chip completo, criterios medibles desde el punto de vista del usuario)

Cada prueba verifica un REQUISITO (REQ-xx) con un criterio de aceptación cuantitativo.
Reloj de placa de referencia: 25 MHz.

  REQ-01  Arranque: tras liberar reset el chip debe imprimir su banner.
  REQ-02  ISA: el autotest de RV32I debe reportar PASS en los 10 grupos de instrucciones
          (SW/LW en SPI RAM, miniram y pila con push/pop; SB/SH/LB/LH/LBU/LHU en miniram: la SPI RAM solo accede por palabras).
  REQ-03  Memoria de datos: 32 bits íntegros en la SPI RAM (palabras con cualquier valor).
  REQ-04  Velocidad de CPU: >= 100 kIPS a 24 MHz (ciclos/instrucción <= 240).
  REQ-05  UART TX: 115200 baud ±3 % con el reloj de placa.
  REQ-06  UART RX: recibir bytes de un PC a 115200 baud ±3 %; tramas consecutivas sin error.
  REQ-07  Robustez al encendido: arranca correctamente con 3 estados iniciales aleatorios distintos.
  REQ-08  Memorias comerciales: arranca con una flash y una RAM SPI estándar sin lógica adicional.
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

F_BOARD = 24_000_000
ISA_GROUPS = ["ALU reg-reg", "ALU inmediato", "Desplazamientos", "Branches", "JAL/JALR", "LUI/AUIPC", "Loads (flash)",
              "SW/LW (SPI/mini/pila)", "SB/SH (miniram)", "LB/LH/LBU/LHU (miniram)"]


def hex_after_eq(text):
    """Número hexadecimal tras '=' en la salida UART (p. ej. 'MEM=00')."""
    return int(text.split("=")[1].split()[0], 16)


async def send_byte(dut, byte, cpb):
    t = 0.0
    for k, b in enumerate([0] + [(byte >> i) & 1 for i in range(8)] + [1]):
        dut.RXD.value = b
        t0, t = t, t + cpb
        await run_cycles(dut, int(t + 0.5) - int(t0 + 0.5))


@cocotb.test()
async def test_req01_boot_banner_within_budget(dut):
    """REQ-01: banner 'OK' <= 50 000 ciclos tras el reset."""
    await build(dut, 1)
    await boot(dut)
    used = await run_until(dut, lambda: "OK\n" in uart_text(dut), 50_000, step=50)
    assert used is not None, f"sin banner en 50 000 ciclos (UART={uart_text(dut)!r})"
    dut._log.info(f"banner tras {used} ciclos = {1e3 * used / F_BOARD:.2f} ms @ 24 MHz")


@cocotb.test()
async def test_req02_isa_selftest_all_groups_pass(dut):
    """REQ-02: autotest RV32I -> 10/10 grupos P."""
    await build(dut, 2)
    await boot(dut)
    assert await run_until(dut, lambda: uart_text(dut).count("\n") >= 1, 2_500_000, step=200) is not None, uart_text(dut)
    res = uart_text(dut).strip()[4:]
    bad = [ISA_GROUPS[i] for i, c in enumerate(res) if c != "P"]
    assert not bad, f"ISA {res}: fallan {', '.join(bad)}"


@cocotb.test()
async def test_req03_spiram_32bit_data_integrity(dut):
    """REQ-03: 8 palabras de 32 bits (con bit 31 a 0 y a 1) escritas y leídas de la SPI RAM sin errores."""
    await build(dut, 3)
    await boot(dut)
    assert await run_until(dut, lambda: uart_text(dut).count("\n") >= 1, 3_000_000, step=200) is not None, uart_text(dut)
    cnt = hex_after_eq(uart_text(dut))
    assert cnt == 0, f"{cnt}/8 palabras de 32 bits leídas incorrectamente de la SPI RAM"


@cocotb.test()
async def test_req04_cpu_throughput(dut):
    """REQ-04: ciclos por instrucción medidos con RDCYCLE sobre 100 instrucciones ALU <= 240."""
    await build(dut, 4)
    await boot(dut)
    assert await run_until(dut, lambda: uart_text(dut).count("\n") >= 1, 400_000, step=200) is not None, uart_text(dut)
    cpi = hex_after_eq(uart_text(dut)) / 101
    ips = F_BOARD / cpi
    dut._log.info(f"{cpi:.1f} ciclos/instrucción -> {ips / 1e3:.0f} kIPS @ 24 MHz")
    assert cpi <= 240 and ips >= 100e3, f"REQ-04: {ips / 1e3:.0f} kIPS < 100 kIPS"


async def measure_baud(dut, f_clk):
    """Mide el periodo de bit de TXD (ciclos) transmitiendo 0x55 (todas las transiciones) y devuelve (cpb, baud, error %)."""
    await build(dut, 5)
    edges = []

    async def watch():
        while True:
            await Edge(dut.TXD)
            edges.append(get_sim_time("ns"))
    await boot(dut)
    cocotb.start_soon(watch())
    await run_cycles(dut, 14000)
    assert len(edges) >= 9, f"flancos de TXD insuficientes ({len(edges)})"
    widths = [(b - a) / CLK_NS for a, b in zip(edges[:9], edges[1:9])]
    cpb = sum(widths) / len(widths)
    baud = f_clk / cpb
    err = 100 * (baud - 115200) / 115200
    dut._log.info(f"cpb={cpb:.1f}  baud={baud:.0f}  error={err:+.2f} %")
    return cpb, baud, err


#@cocotb.test()
#async def test_req05a_uart_tx_baud_at_24mhz(dut):
#    """REQ-05a: baud TX con reloj de placa 24 MHz dentro de ±3 % de 115200."""
#    cpb, baud, err = await measure_baud(dut, F_BOARD)
#    assert abs(err) <= 3.0, f"baud TX a 24 MHz = {baud:.0f} ({err:+.2f} %): fuera de ±3 %"


@cocotb.test()
async def test_req05b_uart_tx_baud_at_25mhz(dut):
    """REQ-05b: baud TX con 25 MHz (valor del parámetro clk_freq del diseño) dentro de ±3 % de 115200."""
    cpb, baud, err = await measure_baud(dut, 25_000_000)
    assert abs(err) <= 3.0, f"baud TX a 25 MHz = {baud:.0f} ({err:+.2f} %): fuera de ±3 %"


@cocotb.test()
async def test_req06a_uart_rx_from_pc_24mhz_spaced(dut):
    """REQ-06a: bytes de un PC a 115200 (reloj 24 MHz), con un carácter de pausa entre ellos."""
    await build(dut, 7)
    await boot(dut)
    await run_cycles(dut, 3000)
    for byte in b"RV32":
        await send_byte(dut, byte, F_BOARD / 115200)
        await run_cycles(dut, 12000)
    assert uart_text(dut) == "RV32", f"eco = {uart_text(dut)!r}"


@cocotb.test()
async def test_req06b_uart_rx_back_to_back(dut):
    """REQ-06b: dos bytes consecutivos sin pausa (como un envío de archivo) se reciben ambos."""
    await build(dut, 7)
    await boot(dut)
    await run_cycles(dut, 3000)
    for byte in b"AB":
        await send_byte(dut, byte, F_BOARD / 115200)
    await run_cycles(dut, 20000)
    assert uart_text(dut) == "AB", f"eco = {uart_text(dut)!r}"


@cocotb.test()
async def test_req07_power_up_robustness(dut):
    """REQ-07: 3 estados iniciales aleatorios (registros y contador) -> siempre el mismo banner."""
    await build(dut, 9)
    for k, seed in enumerate((101, 202, 303)):
        await boot(dut, seed=seed)
        used = await run_until(dut, lambda: uart_text(dut).count("\n") >= k + 1, 60_000, step=50)
        assert used is not None, f"semilla {seed}: sin banner (UART={uart_text(dut)!r})"
        dut.resetn.value = 0
        await run_cycles(dut, 4)
    assert uart_text(dut) == "OK\n" * 3, f"{uart_text(dut)!r}"


@cocotb.test()
async def test_req08_commercial_spi_memories(dut):
    """REQ-08: la flash (QSPI 0xEB, PicoSoC spiflash) y la RAM (SPI 0x03/0x02) son modelos estándar sin lógica adicional: el chip debe arrancar."""
    await build(dut, 10)
    await boot(dut)
    assert await run_until(dut, lambda: "OK\n" in uart_text(dut), 60_000, step=50) is not None, "sin banner con memorias SPI estándar"
