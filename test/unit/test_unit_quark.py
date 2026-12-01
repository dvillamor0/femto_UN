# SPDX-License-Identifier: Apache-2.0
"""
Pruebas cocotb del núcleo FemtoRV32 "Quark" (src/femtorv32_quark.v).

Cubre el ISA completo RV32I + RDCYCLE y el soporte de sistema (CSR, interrupción externa, MRET):
  LUI AUIPC | JAL JALR | BEQ BNE BLT BGE BLTU BGEU | LB LH LW LBU LHU | SB SH SW | ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI |
  ADD SUB SLL SLT SLTU XOR SRL SRA OR AND | RDCYCLE | CSRRW/S/C(I) mstatus mtvec mepc mcause | IRQ | MRET (= ECALL = EBREAK)

Estrategia
----------
* El banco Verilog (unit/tb_unit_quark.v) contiene el DUT, el modelo de memoria con estados de espera aleatorios opcionales (como
  cuando se ejecuta desde SPI), el mini-ensamblador RV32I, el ISS de referencia y arma cada programa con sus expectativas
  (`tc` = nº de prueba, `sub` = caso). Los valores esperados se calculan con funciones independientes del RTL (casos límite:
  0, -1, INT_MIN, INT_MAX, ...) y, en las aleatorias, con el ISS.
* cocotb controla reset e interrupción, ejecuta hasta el halt, lee registros / memoria / traza de fetch y hace los assert.

Notas sobre el núcleo (ver cabecera del .v):
* `reset` es activo en BAJO.  ADDR_WIDTH=24: PC, AUIPC y direcciones load/store se truncan a 24 bits.
* Sólo se soportan accesos alineados.  El banco de registros (macro SRAM) añade un ciclo por instrucción (READ_REGS).
* CAMBIO: ECALL/EBREAK (SYSTEM con funct3 = 0) se ejecutan como MRET (PC <- mepc), ya no como NOP.
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

CPU_CLK_NS = 40
RES_BASE = 0x20000
RF_EXTRA = 1                       # ciclo extra de la SRAM del banco de registros (READ_REGS)
_clk = [None]


def geti(sig, default=None):
    try:
        return int(sig.value)
    except (ValueError, TypeError):
        return default


async def build(dut, tc, sub=0):
    """El banco Verilog arma el escenario: programa en memoria + expectativas (halt_addr, exp_*, info, iss_*)."""
    dut.tc.value, dut.sub.value = tc, sub
    await Timer(1, "ns")
    dut.build.value = 1
    await Timer(1, "ns")
    dut.build.value = 0
    await Timer(1, "ns")


async def do_reset(dut, cycles=5):
    if _clk[0] is None or _clk[0].done():
        _clk[0] = cocotb.start_soon(Clock(dut.clk, CPU_CLK_NS, unit="ns").start())
    dut.irq.value = 0
    dut.reset.value = 0
    await ClockCycles(dut.clk, cycles)
    await FallingEdge(dut.clk)
    dut.reset.value = 1


async def run(dut, max_cycles=400_000, irq_at=(), settle=10):
    """Reset, (pulsos de interrupción en los ciclos `irq_at` tras el reset) y espera a que el núcleo busque la instrucción de halt."""
    await do_reset(dut)
    cyc = 0
    pend = sorted(irq_at)
    while geti(dut.halted, 0) != 1 and cyc < max_cycles:
        step = 1 if pend else 16
        if pend and cyc >= pend[0]:
            dut.irq.value = 1
            await ClockCycles(dut.clk, 1)
            dut.irq.value = 0
            cyc += 1
            pend.pop(0)
            continue
        await ClockCycles(dut.clk, step)
        cyc += step
    assert geti(dut.halted, 0) == 1, f"timeout: no se llegó al halt (0x{int(dut.halt_addr.value):x}) en {max_cycles} ciclos"
    await ClockCycles(dut.clk, settle)
    assert geti(dut.n_err, 0) == 0, "errores del modelo de memoria (X en el bus)"


def rd32(dut, a):
    return int.from_bytes(bytes(int(dut.mem[a + k].value) for k in range(4)), "little")


def rf(dut, i):
    s = str(dut.uut.regfile.u_sram.mem[i].value)[-32:]
    return int(s, 2) if set(s) <= {"0", "1"} else None


def check_results(dut, label):
    """Palabras del buffer de resultados (RES_BASE...) contra las esperadas por el banco (exp_a)."""
    n = int(dut.nexp.value)
    bad = []
    for i in range(n):
        want, got = int(dut.exp_a[i].value), rd32(dut, RES_BASE + 4 * i)
        if got != want:
            bad.append(f"#{i}: got=0x{got:08x} exp=0x{want:08x}")
    assert not bad, f"{label}: {len(bad)}/{n} resultados incorrectos: " + "; ".join(bad[:6])


def check_regs(dut, label=""):
    bad = []
    for k in range(int(dut.exp_n.value)):
        i, want = int(dut.exp_idx[k].value), int(dut.exp_val[k].value)
        got = rf(dut, i) if i else 0
        if got != want:
            bad.append(f"x{i}=0x{(got or 0):08x} esp 0x{want:08x}")
    assert not bad, f"{label}: " + "; ".join(bad[:6])


async def run_tc(dut, tc, label, max_cycles=400_000, regs=False, **kw):
    await build(dut, tc)
    await run(dut, max_cycles, **kw)
    check_results(dut, label)
    if regs:
        check_regs(dut, label)




@cocotb.test()
async def test_reset_and_first_fetch(dut):
    """Tras reset el primer fetch es en RESET_ADDR (0), el siguiente en 4; no hay escrituras y la instrucción se ejecuta."""
    await build(dut, 1)
    await do_reset(dut)
    await ClockCycles(dut.clk, 40)
    ft = [int(dut.ftrace[i].value) for i in range(min(int(dut.nft.value), 4))]
    assert ft[0] == 0, f"primer fetch en 0x{ft[0]:x}, esperado 0"
    assert ft[1] == 4, f"segundo fetch en 0x{ft[1]:x}, esperado 4"
    assert geti(dut.mem_wmask) == 0, "no debe haber escrituras"
    check_regs(dut, "x1")

@cocotb.test()
async def test_lui_auipc(dut):
    """LUI/AUIPC con inmediatos límite; escribir x0 no tiene efecto."""
    await run_tc(dut, 2, "lui/auipc")

@cocotb.test()
async def test_auipc_addr_width_limitation(dut):
    """AUIPC: el Quark trunca a ADDR_WIDTH=24 bits (diferencia respecto a RV32I estricto, por diseño)."""
    await build(dut, 3)
    await run(dut)
    got, strict = rd32(dut, RES_BASE), int(dut.info[0].value)
    if got != strict:
        dut._log.info(f"AUIPC truncado a 24 bits: got=0x{got:08x} RV32I-estricto=0x{strict:08x} (esperado por diseño del Quark)")
    assert got == strict & 0x00FFFFFF, f"AUIPC=0x{got:08x} esperado 0x{strict & 0xFFFFFF:08x}"

@cocotb.test()
async def test_alu_reg_all_ops(dut):
    """10 operaciones registro-registro x 11x11 combinaciones de operandos límite."""
    await run_tc(dut, 4, "alu reg-reg", 3_000_000)

@cocotb.test()
async def test_alu_imm_all_ops(dut):
    """6 operaciones con inmediato x 14 valores x 12 inmediatos límite."""
    await run_tc(dut, 5, "alu imm", 3_000_000)

@cocotb.test()
async def test_shifts_all_amounts(dut):
    """SLL/SRL/SRA e inmediatos SLLI/SRLI/SRAI con todos los desplazamientos 0..31."""
    await run_tc(dut, 6, "shifts", 6_000_000)

@cocotb.test()
async def test_shift_rd_equals_rs(dut):
    """Desplazamientos con rd == rs1 y rs1 == rs2."""
    await run_tc(dut, 7, "shift rd==rs")

@cocotb.test()
async def test_branches_all(dut):
    """6 branches x 100 pares de operandos (tomado / no tomado)."""
    await run_tc(dut, 8, "branches", 3_000_000)

@cocotb.test()
async def test_branch_backward_loops(dut):
    """Bucles con salto hacia atrás (BNE, BGE, BLTU) y JAL de 1.6 KB hacia adelante."""
    await run_tc(dut, 9, "loops")

@cocotb.test()
async def test_branch_far_offsets(dut):
    """Offsets de branch al límite (+4092 / -4096) y JAL lejano."""
    await run_tc(dut, 10, "far offsets")

@cocotb.test()
async def test_jal(dut):
    """JAL: enlace PC+4, salto adelante/atrás, rd = x0."""
    await run_tc(dut, 11, "jal")

@cocotb.test()
async def test_jalr(dut):
    """JALR: destino (rs1+imm)&~1, enlace PC+4, rd == rs1, offsets extremos."""
    await run_tc(dut, 12, "jalr")

@cocotb.test()
async def test_load_store_all_widths(dut):
    """LB/LBU/LH/LHU/LW con signo y todos los desplazamientos, offsets negativos, rd = x0."""
    await run_tc(dut, 13, "loads", 3_000_000)

@cocotb.test()
async def test_store_widths_and_lanes(dut):
    """SB/SH/SW en todos los carriles: sólo cambian los bytes escritos."""
    await build(dut, 14)
    await run(dut)
    base = int(dut.info[0].value)
    bad = [f"byte {i}: got={int(dut.mem[base + i].value):02x} exp={int(dut.exp_m[i].value):02x}"
           for i in range(32) if int(dut.mem[base + i].value) != int(dut.exp_m[i].value)]
    assert not bad, "bytes de memoria distintos tras stores: " + "; ".join(bad[:5])

@cocotb.test()
async def test_x0_hardwired_zero(dut):
    """x0 vale siempre 0 aunque se escriba; no se almacena en la SRAM."""
    await run_tc(dut, 15, "x0")
    assert rf(dut, 0) == 0, "x0 nunca debe escribirse en la SRAM"

@cocotb.test()
async def test_rdcycle_monotonic_and_cpi(dut):
    """RDCYCLE crece y la diferencia entre lecturas es exacta: (3 + READ_REGS) ciclos por instrucción sin esperas."""
    await build(dut, 16)
    await run(dut)
    n = int(dut.info[0].value)
    c1, c2, c3, c4 = (rd32(dut, RES_BASE + 4 * i) for i in range(4))
    cpi = 3 + RF_EXTRA
    assert c2 > c1, "cycles no crece"
    assert c2 - c1 == cpi * (n + 1), f"delta N NOP + RDCYCLE = {c2 - c1}, esperado {cpi * (n + 1)}"
    assert c4 - c3 == cpi * 3, f"delta 2 NOP + RDCYCLE = {c4 - c3}, esperado {cpi * 3}"

@cocotb.test()
async def test_cycles_per_instruction(dut):
    """Ciclos por clase de instrucción sin estados de espera (RDCYCLE antes y después de cada una)."""
    await build(dut, 17)
    await run(dut)
    g = [rd32(dut, RES_BASE + 4 * i) for i in range(9)]
    cpi, x = 3 + RF_EXTRA, RF_EXTRA
    dut._log.info(f"delta ciclos (incluye RDCYCLE={cpi}): alu={g[0]} lw={g[1]} sw={g[2]} slli0={g[3]} slli1={g[4]} srai31={g[5]} "
                  f"beq_nt={g[6]} beq_t={g[7]} jal={g[8]}")
    exp = [cpi + 3 + x, cpi + 4 + x, cpi + 4 + x, cpi + 4 + x, cpi + 5 + x, cpi + 35 + x, cpi + 3 + x, cpi + 3 + x, cpi + 3 + x]
    names = ["alu", "lw", "sw", "slli 0", "slli 1", "srai 31", "beq no tomado", "beq tomado", "jal"]
    bad = [f"{n}: {a} (esp {b})" for n, a, b in zip(names, g, exp) if a != b]
    assert not bad, "; ".join(bad)

@cocotb.test()
async def test_program_fibonacci(dut):
    """Programa pequeño: Fibonacci(20), suma de arreglo y copia de bytes."""
    await run_tc(dut, 18, "programa")

@cocotb.test()
async def test_random_vs_iss_no_wait(dut):
    """12 programas aleatorios de 250 elementos (ALU, loads/stores, saltos) sin esperas: traza de PC, 32 registros y memoria = ISS."""
    await build(dut, 19, 0)
    n = int(dut.nsub.value)
    for sub in range(n):
        await build(dut, 19, sub)
        assert int(dut.info[1].value) == 0, "el ISS del banco no pudo ejecutar el programa"
        await run(dut, 600_000)
        # traza de PC (fetch) contra el ISS
        nit = int(dut.info[0].value)
        halt = int(dut.halt_addr.value)
        hw = []
        for i in range(min(int(dut.nft.value), 65536)):
            hw.append(int(dut.ftrace[i].value))
            if hw[-1] == halt:
                break
        iss = [int(dut.iss_trace[i].value) for i in range(nit)]
        if hw != iss:
            i = next((k for k, (a, b) in enumerate(zip(hw, iss)) if a != b), min(len(hw), len(iss)))
            raise AssertionError(f"caso {sub}: traza de PC distinta en el paso {i}: hw={[hex(x) for x in hw[i:i+3]]} iss={[hex(x) for x in iss[i:i+3]]}")
        check_regs(dut, f"caso {sub} registros vs ISS")
        dmem = [int(dut.mem[0x20000 + o].value) for o in range(0x400)]
        dref = [int(dut.iss_mem[0x20000 + o].value) for o in range(0x400)]
        assert dmem == dref, f"caso {sub}: memoria de datos distinta del ISS"

@cocotb.test()
async def test_random_vs_iss_with_wait_states(dut):
    """Igual con estados de espera aleatorios en lectura y escritura (como la SPI)."""
    await build(dut, 20, 0)
    n = int(dut.nsub.value)
    for sub in range(n):
        await build(dut, 20, sub)
        assert int(dut.info[1].value) == 0, "el ISS del banco no pudo ejecutar el programa"
        await run(dut, 600_000)
        # traza de PC (fetch) contra el ISS
        nit = int(dut.info[0].value)
        halt = int(dut.halt_addr.value)
        hw = []
        for i in range(min(int(dut.nft.value), 65536)):
            hw.append(int(dut.ftrace[i].value))
            if hw[-1] == halt:
                break
        iss = [int(dut.iss_trace[i].value) for i in range(nit)]
        if hw != iss:
            i = next((k for k, (a, b) in enumerate(zip(hw, iss)) if a != b), min(len(hw), len(iss)))
            raise AssertionError(f"caso {sub}: traza de PC distinta en el paso {i}: hw={[hex(x) for x in hw[i:i+3]]} iss={[hex(x) for x in iss[i:i+3]]}")
        check_regs(dut, f"caso {sub} registros vs ISS")
        dmem = [int(dut.mem[0x20000 + o].value) for o in range(0x400)]
        dref = [int(dut.iss_mem[0x20000 + o].value) for o in range(0x400)]
        assert dmem == dref, f"caso {sub}: memoria de datos distinta del ISS"

@cocotb.test()
async def test_csr_mtvec_mstatus_rw(dut):
    """CSRRW/S/C y sus variantes inmediatas sobre mtvec (ADDR_WIDTH bits) y mstatus.MIE."""
    await run_tc(dut, 21, "csr rw")

@cocotb.test()
async def test_csr_mepc_mcause_readonly(dut):
    """mepc y mcause no son escribibles por software; cycleh arranca en 0."""
    await run_tc(dut, 22, "csr ro")

@cocotb.test()
async def test_irq_taken_mepc_mcause_mret(dut):
    """IRQ con MIE=1: salta a mtvec, mcause=1 en el handler, mepc apunta a main, MRET retorna."""
    await build(dut, 23)
    await run(dut, irq_at=[100])
    assert rd32(dut, RES_BASE) == 20, "main no completó (x5 != 20)"
    assert rd32(dut, RES_BASE + 4) == 1, "el handler debía correr una vez"
    mepc = rd32(dut, RES_BASE + 8)
    assert mepc != 0 and mepc < 0x200 and mepc % 4 == 0, f"mepc=0x{mepc:x} debe apuntar a la instrucción siguiente de main (alineada)"
    assert rd32(dut, RES_BASE + 12) == 0x80000000, "mcause=1 dentro del handler"
    assert rd32(dut, RES_BASE + 16) == 0, "mcause=0 tras MRET"
    assert rd32(dut, RES_BASE + 20) == mepc, "mepc se conserva tras MRET"

@cocotb.test()
async def test_irq_return_with_ecall(dut):
    """ECALL en el handler se ejecuta como MRET (PC <- mepc), mcause vuelve a 0."""
    await build(dut, 24)
    await run(dut, irq_at=[100])
    assert rd32(dut, RES_BASE) == 20 and rd32(dut, RES_BASE + 4) == 1, "main completo y handler una vez"
    assert rd32(dut, RES_BASE + 16) == 0, "mcause=0 tras ECALL"

@cocotb.test()
async def test_irq_return_with_ebreak(dut):
    """EBREAK en el handler se ejecuta como MRET (PC <- mepc), mcause vuelve a 0."""
    await build(dut, 25)
    await run(dut, irq_at=[100])
    assert rd32(dut, RES_BASE) == 20 and rd32(dut, RES_BASE + 4) == 1, "main completo y handler una vez"
    assert rd32(dut, RES_BASE + 16) == 0, "mcause=0 tras EBREAK"

@cocotb.test()
async def test_irq_masked_when_mie0(dut):
    """Con MIE=0 la interrupción no se atiende."""
    await build(dut, 26)
    await run(dut, irq_at=[100])
    assert rd32(dut, RES_BASE) == 20 and rd32(dut, RES_BASE + 4) == 0, "con MIE=0 el handler no debe correr"

@cocotb.test()
async def test_irq_pending_taken_after_enable(dut):
    """La petición queda recordada (sticky) mientras MIE=0 y se atiende al habilitar MIE."""
    await build(dut, 27)
    await run(dut, irq_at=[30])
    assert rd32(dut, RES_BASE) == 0, "con MIE=0 no se atiende"
    assert rd32(dut, RES_BASE + 4) == 1, "atendida una vez al habilitar MIE"

@cocotb.test()
async def test_irq_no_nesting_second_waits_mret(dut):
    """2ª petición durante el handler (mcause=1): no anida, se atiende tras el MRET (handler dos veces)."""
    await build(dut, 28)
    await run(dut, irq_at=[100, 130])
    assert rd32(dut, RES_BASE) == 20 and rd32(dut, RES_BASE + 4) == 2, "main completo y handler dos veces (sin anidar)"

@cocotb.test()
async def test_ecall_without_irq_jumps_to_mepc(dut):
    """Sin interrupción previa mepc=0: ECALL salta a RESET_ADDR (ya no es NOP)."""
    await build(dut, 29)
    await do_reset(dut)
    await ClockCycles(dut.clk, 200)
    ft = [int(dut.ftrace[i].value) for i in range(3)]
    assert ft == [0, 4, 0], f"fetch {ft}: tras ECALL el PC debía volver a mepc = 0"
    assert rf(dut, 6) != 0x7AD, "la instrucción tras ECALL no debe ejecutarse"
