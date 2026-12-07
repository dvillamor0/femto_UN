# SPDX-License-Identifier: Apache-2.0
"""
Pruebas cocotb del banco de registros con latches (src/femto_regfile_latch.v; también la variante
de celdas sky130 y la de flops, ver Makefile). Comprueba datos, direcciones (grupos
0-15 / 16-31), independencia entre registros y el protocolo de latencia del núcleo:

    ciclo N   : rd_en=1, rd_addr1 = A, rd_addr2 = B   (el banco muestrea A y B en el
                                                        flanco que cierra N)
    ciclo N+1 : rd_en=0                               (en el flanco que cierra N+1 se
                                                        capturan rd_data1 y rd_data2)

Los dos operandos salen a la vez (un solo ciclo de lectura). Todas las entradas
cambian tras el flanco de bajada.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLK_NS = 40


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    dut.rd_en.value = 0
    dut.wr_en.value = 0
    dut.rd_addr1.value = 0
    dut.rd_addr2.value = 0
    dut.wr_addr.value = 0
    dut.wr_data.value = 0
    await FallingEdge(dut.clk)


async def rf_write(dut, addr, data):
    await FallingEdge(dut.clk)
    dut.rd_en.value = 0
    dut.wr_en.value = 1
    dut.wr_addr.value = addr
    dut.wr_data.value = data
    await FallingEdge(dut.clk)      # el flanco de subida intermedio muestrea la escritura
    dut.wr_en.value = 0


async def rf_read2(dut, a, b):
    """Lee a (puerto 1 -> rd_data1) y b (puerto 0 -> rd_data2) a la vez, como el núcleo."""
    await FallingEdge(dut.clk)
    dut.wr_en.value = 0
    dut.rd_en.value = 1
    dut.rd_addr1.value = a
    dut.rd_addr2.value = b
    await FallingEdge(dut.clk)      # el flanco de subida intermedio muestrea las direcciones
    dut.rd_en.value = 0
    await RisingEdge(dut.clk)       # captura (READ_REGS)
    return dut.rd_data1.value, dut.rd_data2.value


def to_int(v):
    return int(v)


@cocotb.test()
async def test_write_read_same_register(dut):
    await start(dut)
    await rf_write(dut, 1, 0x12345678)
    da, db = await rf_read2(dut, 1, 1)
    assert to_int(da) == 0x12345678 and to_int(db) == 0x12345678


@cocotb.test()
async def test_independent_registers(dut):
    await start(dut)
    await rf_write(dut, 1, 0xAAAA5555)
    await rf_write(dut, 2, 0x0F0F0F0F)
    da, db = await rf_read2(dut, 1, 2)
    assert to_int(da) == 0xAAAA5555 and to_int(db) == 0x0F0F0F0F
    da, db = await rf_read2(dut, 2, 1)         # orden inverso
    assert to_int(da) == 0x0F0F0F0F and to_int(db) == 0xAAAA5555


@cocotb.test()
async def test_both_groups_and_last_register(dut):
    """Direcciones 15/16 (cambio de grupo) y 31 (última): sin solapes entre ellas."""
    await start(dut)
    vals = {15: 0x0000000F, 16: 0x00000010, 31: 0xDEADBEEF}
    for a, v in vals.items():
        await rf_write(dut, a, v)
    da, db = await rf_read2(dut, 15, 16)
    assert (to_int(da), to_int(db)) == (vals[15], vals[16])
    da, db = await rf_read2(dut, 31, 15)
    assert (to_int(da), to_int(db)) == (vals[31], vals[15])


@cocotb.test()
async def test_full_sweep_no_aliasing(dut):
    await start(dut)
    rng = random.Random(7)
    ref = {a: rng.getrandbits(32) for a in range(1, 32)}
    for a, v in ref.items():
        await rf_write(dut, a, v)
    for a in range(1, 31):
        da, db = await rf_read2(dut, a, a + 1)
        assert to_int(da) == ref[a], f"x{a}: {to_int(da):08x} != {ref[a]:08x}"
        assert to_int(db) == ref[a + 1], f"x{a + 1}: {to_int(db):08x} != {ref[a + 1]:08x}"


@cocotb.test()
async def test_overwrite(dut):
    await start(dut)
    await rf_write(dut, 5, 0x11111111)
    await rf_write(dut, 5, 0x22222222)
    da, _ = await rf_read2(dut, 5, 5)
    assert to_int(da) == 0x22222222


@cocotb.test()
async def test_data_valid_in_capture_cycle(dut):
    """Latencia: los dos operandos son validos (sin X) durante TODO el ciclo de captura N+1."""
    await start(dut)
    await rf_write(dut, 3, 0xCAFEF00D)
    await FallingEdge(dut.clk)
    dut.wr_en.value = 0
    dut.rd_en.value = 1
    dut.rd_addr1.value = 3
    dut.rd_addr2.value = 3
    await FallingEdge(dut.clk)
    dut.rd_en.value = 0
    await RisingEdge(dut.clk)                 # empieza N+1
    await Timer(3, unit="ns")
    assert to_int(dut.rd_data1.value) == 0xCAFEF00D and to_int(dut.rd_data2.value) == 0xCAFEF00D
    await FallingEdge(dut.clk)                # mitad de N+1: siguen validos
    assert to_int(dut.rd_data1.value) == 0xCAFEF00D and to_int(dut.rd_data2.value) == 0xCAFEF00D


@cocotb.test()
async def test_read_right_after_write(dut):
    """Lectura en el ciclo inmediatamente posterior a la escritura (sin hueco): ve el dato nuevo."""
    await start(dut)
    await rf_write(dut, 7, 0x01010101)
    await rf_write(dut, 8, 0x02020202)
    await FallingEdge(dut.clk)
    dut.rd_en.value = 0
    dut.wr_en.value = 1                      # ciclo N: escribe x9
    dut.wr_addr.value = 9
    dut.wr_data.value = 0x99999999
    await FallingEdge(dut.clk)               # mitad de N+1: la palabra se acaba de cerrar
    dut.wr_en.value = 0
    dut.rd_en.value = 1                      # lectura pegada a la escritura
    dut.rd_addr1.value = 9
    dut.rd_addr2.value = 7
    await FallingEdge(dut.clk)
    dut.rd_en.value = 0
    await RisingEdge(dut.clk)
    assert to_int(dut.rd_data1.value) == 0x99999999 and to_int(dut.rd_data2.value) == 0x01010101


@cocotb.test()
async def test_x0_reads_zero(dut):
    """x0 no se almacena: aunque se intente escribir, se lee 0 y no corrompe a los vecinos."""
    await start(dut)
    await rf_write(dut, 1, 0x11111111)
    await rf_write(dut, 0, 0xFFFFFFFF)
    da, db = await rf_read2(dut, 0, 1)
    assert to_int(da) == 0 and to_int(db) == 0x11111111
    da, db = await rf_read2(dut, 1, 0)
    assert to_int(da) == 0x11111111 and to_int(db) == 0


@cocotb.test()
async def test_rs1_holds_while_rs2_is_read(dut):
    """Un solo arbol de lectura: rs1 se guarda y no cambia aunque rs2 se lea en el ciclo siguiente."""
    await start(dut)
    await rf_write(dut, 20, 0xA0A0A0A0)
    await rf_write(dut, 21, 0xB1B1B1B1)
    await FallingEdge(dut.clk)
    dut.wr_en.value = 0
    dut.rd_en.value = 1
    dut.rd_addr1.value = 20
    dut.rd_addr2.value = 21
    await FallingEdge(dut.clk)
    dut.rd_en.value = 0
    dut.rd_addr1.value = 5                    # las direcciones ya no importan tras el muestreo
    dut.rd_addr2.value = 6
    await RisingEdge(dut.clk)
    assert to_int(dut.rd_data1.value) == 0xA0A0A0A0 and to_int(dut.rd_data2.value) == 0xB1B1B1B1
