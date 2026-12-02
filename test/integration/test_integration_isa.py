# SPDX-License-Identifier: Apache-2.0
"""
INTEGRACIÓN POR INSTRUCCIÓN  (femto completo: banco Verilog femto_TB + cocotb)

Una prueba por cada instrucción del Quark (RV32I + RDCYCLE) y por el soporte de sistema (CSR, interrupción externa, MRET):
  LUI AUIPC | JAL JALR | BEQ BNE BLT BGE BLTU BGEU | LB LBU LH LHU LW | SW SB SH |
  ADD SUB SLL SLT SLTU XOR SRL SRA OR AND | ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI | RDCYCLE | CSR / IRQ / MRET / ECALL / EBREAK

"Integración" = la instrucción recorre TODO el camino real: se busca en la SPI Flash (QSPI), se ejecuta en el núcleo y, si accede a
datos, pasa por el decodificador hacia la flash o la SPI RAM.  El banco Verilog (integration/tb_integration_isa.v) arma el programa
y calcula la referencia con su ISS (traza de PC y registros); cocotb comprueba:
  1. la traza de direcciones de búsqueda de instrucciones que ve el bus (todas con cs = flash) es idéntica a la del ISS;
  2. los registros resultantes coinciden con el ISS;
  3. los accesos de datos (loads/stores) se enrutan al periférico correcto.
NOTA (cambio de RTL): ECALL / EBREAK ya NO son NOP: se ejecutan como MRET (PC <- mepc).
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

DATA = 0x2000                                       # constantes en la flash
CS_FLASH, CS_RAM, CS_UART = 0b0000001, 0b1000000, 0b0100000


class BusMonitor:
    """Registra cada acceso de la CPU: tipo, dirección, cs[6:0], estado de la CPU."""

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


async def run_case(dut, tc, max_cycles=900_000):
    """Arma el escenario `tc` en el banco Verilog, arranca la CPU y compara contra el ISS del banco."""
    await build(dut, tc)
    mon = BusMonitor(dut)
    cocotb.start_soon(mon.run())
    await boot(dut)
    await run_to_halt(dut, max_cycles)
    halt = int(dut.halt_addr.value)
    assert int(dut.info[1].value) == 0, "el ISS del banco no pudo ejecutar el programa"
    # 1) búsqueda de instrucciones: siempre de la flash y con la misma traza que el ISS
    fetch = [e for e in mon.events if e["state"] == 1]
    off = [hex(e["addr"]) for e in fetch if e["cs"] != CS_FLASH]
    assert not off, f"búsqueda de instrucciones fuera de la flash: {off[:4]}"
    hw = []
    for e in fetch:
        hw.append(e["addr"])
        if e["addr"] == halt:
            break
    iss = [int(dut.iss_trace[i].value) for i in range(int(dut.info[0].value))]
    if hw != iss:
        i = next((k for k, (a, b) in enumerate(zip(hw, iss)) if a != b), min(len(hw), len(iss)))
        raise AssertionError(f"traza de PC distinta en el paso {i}: bus={[hex(x) for x in hw[i:i+3]]} "
                             f"ISS={[hex(x) for x in iss[i:i+3]]}")
    # 2) registros (y palabras de RAM) contra la referencia del banco
    check_exp(dut, "vs ISS")
    return mon


def data_events(mon):
    """Accesos de datos (todo lo que no es FETCH)."""
    return [e for e in mon.events if e["state"] != 1]


async def run_irq(dut, tc, n_pulses, first_cyc, gap_cyc):
    """Programa con handler en 0x1000 (lo arma el banco). cocotb genera las peticiones de interrupción (pulsos de 1 ciclo)."""
    await build(dut, tc)
    await boot(dut)
    await ClockCycles(dut.clk, first_cyc)
    for _ in range(n_pulses):
        dut.irq.value = 1
        await ClockCycles(dut.clk, 1)
        dut.irq.value = 0
        await ClockCycles(dut.clk, gap_cyc)
    await run_to_halt(dut, 900_000)
    check_exp(dut)



@cocotb.test()
async def test_isa_lui(dut):
    """LUI: carga inmediata superior (incl. 0 y bit 31)."""
    await run_case(dut, 1)

@cocotb.test()
async def test_isa_auipc(dut):
    """AUIPC: PC + imm<<12 (truncado a 24 bits en el Quark)."""
    await run_case(dut, 2)

@cocotb.test()
async def test_isa_jal(dut):
    """JAL: enlace PC+4, salto adelante; las instrucciones saltadas no se buscan en la flash; bucle hacia atrás."""
    await run_case(dut, 3)
    for r in (6, 7, 9, 10, 14):
        assert reg(dut, r) != 0x7AD, f"JAL no saltó la instrucción que escribe x{r}"

@cocotb.test()
async def test_isa_jalr(dut):
    """JALR: destino = (rs1+imm)&~1 (bit 0 forzado a 0), enlace PC+4, rd==rs1."""
    await run_case(dut, 4)
    for r in (6, 10, 13):
        assert reg(dut, r) != 0x7AD, f"JALR no saltó la instrucción que escribe x{r}"

@cocotb.test()
async def test_isa_beq(dut):
    """BEQ: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 5)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_bne(dut):
    """BNE: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 6)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_blt(dut):
    """BLT: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 7)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_bge(dut):
    """BGE: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 8)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_bltu(dut):
    """BLTU: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 9)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_bgeu(dut):
    """BGEU: tomado, no tomado y salto hacia atrás (bucle de 3 vueltas); la traza en la flash lo refleja."""
    await run_case(dut, 10)
    assert reg(dut, 14) == 3, f"vueltas del bucle hacia atrás: x14={reg(dut, 14)} (esp 3)"

@cocotb.test()
async def test_isa_lb(dut):
    """LB: lee de la SPI Flash (datos constantes) con todos los desplazamientos y signo."""
    mon = await run_case(dut, 11)
    d = data_events(mon)
    bad = [hex(e["addr"]) for e in d if e["cs"] != CS_FLASH]
    assert not bad, f"accesos de datos no enrutados a la flash: {bad[:4]}"
    words = {e["addr"] & ~3 for e in d}
    assert DATA in words and DATA + 4 in words, f"no se vieron los accesos esperados: {sorted(hex(w) for w in words)}"

@cocotb.test()
async def test_isa_lbu(dut):
    """LBU: lee de la SPI Flash (datos constantes) con todos los desplazamientos y signo."""
    mon = await run_case(dut, 12)
    d = data_events(mon)
    bad = [hex(e["addr"]) for e in d if e["cs"] != CS_FLASH]
    assert not bad, f"accesos de datos no enrutados a la flash: {bad[:4]}"
    words = {e["addr"] & ~3 for e in d}
    assert DATA in words and DATA + 4 in words, f"no se vieron los accesos esperados: {sorted(hex(w) for w in words)}"

@cocotb.test()
async def test_isa_lh(dut):
    """LH: lee de la SPI Flash (datos constantes) con todos los desplazamientos y signo."""
    mon = await run_case(dut, 13)
    d = data_events(mon)
    bad = [hex(e["addr"]) for e in d if e["cs"] != CS_FLASH]
    assert not bad, f"accesos de datos no enrutados a la flash: {bad[:4]}"
    words = {e["addr"] & ~3 for e in d}
    assert DATA in words and DATA + 4 in words, f"no se vieron los accesos esperados: {sorted(hex(w) for w in words)}"

@cocotb.test()
async def test_isa_lhu(dut):
    """LHU: lee de la SPI Flash (datos constantes) con todos los desplazamientos y signo."""
    mon = await run_case(dut, 14)
    d = data_events(mon)
    bad = [hex(e["addr"]) for e in d if e["cs"] != CS_FLASH]
    assert not bad, f"accesos de datos no enrutados a la flash: {bad[:4]}"
    words = {e["addr"] & ~3 for e in d}
    assert DATA in words and DATA + 4 in words, f"no se vieron los accesos esperados: {sorted(hex(w) for w in words)}"

@cocotb.test()
async def test_isa_lw(dut):
    """LW: lee de la SPI Flash (datos constantes) con todos los desplazamientos y signo."""
    mon = await run_case(dut, 15)
    d = data_events(mon)
    bad = [hex(e["addr"]) for e in d if e["cs"] != CS_FLASH]
    assert not bad, f"accesos de datos no enrutados a la flash: {bad[:4]}"
    words = {e["addr"] & ~3 for e in d}
    assert DATA in words and DATA + 4 in words, f"no se vieron los accesos esperados: {sorted(hex(w) for w in words)}"

@cocotb.test()
async def test_isa_sw(dut):
    """SW: escribe una palabra en la SPI RAM (enrutada por cs[6]); la RAM externa la recibe y lw la devuelve."""
    mon = await run_case(dut, 16, 2_000_000)
    bad = [hex(e["addr"]) for e in mon.events if e["kind"] == "W" and e["cs"] != CS_RAM]
    assert not bad, f"escrituras no enrutadas a la SPI RAM: {bad[:4]}"

@cocotb.test()
async def test_isa_sb(dut):
    """SB: escribe sólo el byte indicado en la SPI RAM (carril de byte según mem_wmask)."""
    await run_case(dut, 17, 3_000_000)

@cocotb.test()
async def test_isa_sh(dut):
    """SH: escribe sólo el halfword indicado en la SPI RAM (carril según mem_wmask)."""
    await run_case(dut, 18, 3_000_000)

@cocotb.test()
async def test_isa_add(dut):
    """ADD: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 19)

@cocotb.test()
async def test_isa_sub(dut):
    """SUB: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 20)

@cocotb.test()
async def test_isa_sll(dut):
    """SLL: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 21)

@cocotb.test()
async def test_isa_slt(dut):
    """SLT: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 22)

@cocotb.test()
async def test_isa_sltu(dut):
    """SLTU: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 23)

@cocotb.test()
async def test_isa_xor(dut):
    """XOR: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 24)

@cocotb.test()
async def test_isa_srl(dut):
    """SRL: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 25)

@cocotb.test()
async def test_isa_sra(dut):
    """SRA: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 26)

@cocotb.test()
async def test_isa_or(dut):
    """OR: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 27)

@cocotb.test()
async def test_isa_and(dut):
    """AND: operación registro-registro con operandos límite y rd == rs1."""
    await run_case(dut, 28)

@cocotb.test()
async def test_isa_addi(dut):
    """ADDI: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 29)

@cocotb.test()
async def test_isa_slti(dut):
    """SLTI: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 30)

@cocotb.test()
async def test_isa_sltiu(dut):
    """SLTIU: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 31)

@cocotb.test()
async def test_isa_xori(dut):
    """XORI: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 32)

@cocotb.test()
async def test_isa_ori(dut):
    """ORI: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 33)

@cocotb.test()
async def test_isa_andi(dut):
    """ANDI: operación con inmediato de 12 bits con signo extendido."""
    await run_case(dut, 34)

@cocotb.test()
async def test_isa_slli(dut):
    """SLLI: desplazamiento por inmediato (0..31); rellena con signo en SRAI."""
    await run_case(dut, 35)

@cocotb.test()
async def test_isa_srli(dut):
    """SRLI: desplazamiento por inmediato (0..31); rellena con signo en SRAI."""
    await run_case(dut, 36)

@cocotb.test()
async def test_isa_srai(dut):
    """SRAI: desplazamiento por inmediato (0..31); rellena con signo en SRAI."""
    await run_case(dut, 37)

@cocotb.test()
async def test_isa_rdcycle(dut):
    """RDCYCLE: contador de ciclos monótono; cada instrucción desde la flash (QSPI) cuesta ~114 ciclos."""
    await build(dut, 38)
    await boot(dut)
    await run_to_halt(dut, 300_000)
    d1, d2 = reg(dut, 8), reg(dut, 10)
    dut._log.info(f"RDCYCLE delta(11 instr)={d1}  delta(2 instr)={d2}")
    assert 108 * 11 <= d1 <= 125 * 11, f"delta cycles de 11 instrucciones fuera de rango: {d1}"
    assert 108 * 2 <= d2 <= 125 * 2, f"delta cycles de 2 instrucciones fuera de rango: {d2}"
    assert reg(dut, 6) != reg(dut, 5) and reg(dut, 9) != reg(dut, 6), "RDCYCLE no avanza"

@cocotb.test()
async def test_isa_csr_mtvec_rw(dut):
    """CSRRW/CSRRS/CSRRWI/CSRRSI/CSRRCI sobre mtvec: lectura previa y valor resultante."""
    await build(dut, 39)
    await boot(dut)
    await run_to_halt(dut, 900_000)
    check_exp(dut, "mtvec")

@cocotb.test()
async def test_isa_csr_mstatus_mie(dut):
    """mstatus.MIE (bit 3): se activa con CSRRSI y se limpia con CSRRCI."""
    await build(dut, 40)
    await boot(dut)
    await run_to_halt(dut, 900_000)
    check_exp(dut, "mstatus")

@cocotb.test()
async def test_isa_csr_mepc_mcause_readonly(dut):
    """mepc y mcause no son escribibles por software (CSRRW no cambia nada); cycleh arranca en 0."""
    await build(dut, 41)
    await boot(dut)
    await run_to_halt(dut, 900_000)
    check_exp(dut, "mepc/mcause/cycleh")

@cocotb.test()
async def test_isa_irq_taken_and_mret(dut):
    """Interrupción externa con MIE=1: salta a mtvec, mcause=1 en el handler, MRET vuelve a mepc y main termina."""
    await run_irq(dut, 42, 1, 1200, 100)
    mepc = reg(dut, 21)
    assert mepc and mepc < 0x200 and mepc % 4 == 0, f"mepc=0x{mepc:x} debe apuntar a main y estar alineado"

@cocotb.test()
async def test_isa_irq_return_with_ecall(dut):
    """ECALL en el handler se ejecuta como MRET (PC <- mepc)."""
    await run_irq(dut, 43, 1, 1200, 100)

@cocotb.test()
async def test_isa_irq_return_with_ebreak(dut):
    """EBREAK en el handler se ejecuta como MRET (PC <- mepc)."""
    await run_irq(dut, 44, 1, 1200, 100)

@cocotb.test()
async def test_isa_irq_masked_when_mie0(dut):
    """Con MIE=0 la interrupción no se atiende: el handler no corre y main termina."""
    await run_irq(dut, 45, 1, 1200, 100)

@cocotb.test()
async def test_isa_irq_no_nesting_pending(dut):
    """Una 2ª petición durante el handler (mcause=1) no anida: se atiende tras el MRET (handler dos veces)."""
    await run_irq(dut, 46, 2, 1200, 1500)
