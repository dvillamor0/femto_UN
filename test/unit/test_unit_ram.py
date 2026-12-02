# SPDX-License-Identifier: Apache-2.0
"""
Mini RAM y RAM de pila (src/femto_miniram.v, src/femto_stackram.v + modelos de macro).
Protocolo del núcleo: rd=1 un ciclo (EXECUTE) -> el dato se captura al final del ciclo
siguiente (WAIT_ALU_OR_MEM); escritura: wmask != 0 un ciclo. Entradas cambian tras el
flanco de bajada; el dato se lee justo antes del flanco de subida (como el núcleo).
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLK_NS = 40


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    dut.sel.value = 0
    dut.rd.value = 0
    dut.wmask.value = 0
    dut.word_addr.value = 0
    dut.wdata.value = 0
    await FallingEdge(dut.clk)


async def write(dut, sel, word, data, mask=0xF):
    await FallingEdge(dut.clk)
    dut.sel.value = sel
    dut.rd.value = 0
    dut.wmask.value = mask
    dut.word_addr.value = word
    dut.wdata.value = data
    await FallingEdge(dut.clk)
    dut.wmask.value = 0


async def read(dut, sel, word):
    await FallingEdge(dut.clk)
    dut.sel.value = sel
    dut.wmask.value = 0
    dut.rd.value = 1
    dut.word_addr.value = word
    await FallingEdge(dut.clk)      # la macro muestrea la dirección en el flanco intermedio
    dut.rd.value = 0
    await RisingEdge(dut.clk)       # el núcleo captura aquí (fin de WAIT_ALU_OR_MEM)
    return int(dut.rdata.value)


@cocotb.test()
async def test_word_rw_both_rams(dut):
    await start(dut)
    for sel in (0, 1):
        for w in (0, 1, 15, 31):
            await write(dut, sel, w, 0xA5000000 | (sel << 16) | w)
        for w in (0, 1, 15, 31):
            assert await read(dut, sel, w) == (0xA5000000 | (sel << 16) | w)


@cocotb.test()
async def test_rams_are_independent(dut):
    await start(dut)
    await write(dut, 0, 3, 0x11111111)
    await write(dut, 1, 3, 0x22222222)
    assert await read(dut, 0, 3) == 0x11111111
    assert await read(dut, 1, 3) == 0x22222222


@cocotb.test()
async def test_byte_write_mask(dut):
    """sb/sh: solo cambian los bytes enmascarados (la pila y .bss usan char/short)."""
    await start(dut)
    await write(dut, 0, 7, 0xFFFFFFFF)
    await write(dut, 0, 7, 0x00000012, mask=0b0001)
    await write(dut, 0, 7, 0x00340000, mask=0b0100)
    assert await read(dut, 0, 7) == 0xFF34FF12
    # la SRAM arranca con X: se inicializa la palabra completa antes de la escritura parcial,
    # si no los bytes no escritos se leen como X y int() falla
    await write(dut, 1, 7, 0xFFFFFFFF)
    await write(dut, 1, 7, 0x0000ABCD, mask=0b0011)
    assert await read(dut, 1, 7) == 0xFFFFABCD


@cocotb.test()
async def test_no_write_without_mask(dut):
    await start(dut)
    await write(dut, 0, 9, 0xCAFEBABE)
    await write(dut, 0, 9, 0x0, mask=0)
    assert await read(dut, 0, 9) == 0xCAFEBABE
