# SPDX-License-Identifier: Apache-2.0
# Pruebas de femto_UN con testbenches Verilog nativos (iverilog + vvp + GTKWave).
# Estructura del flujo tomada del Makefile de https://github.com/cicamargoba/VLSI/tree/main/femtoRV
# (iverilog -> a.out -> vvp -> gtkwave); aqui cada prueba corre en su propia simulacion y guarda su .fst.
#
#   make                    # todo (unit, integration, functional, e2e, acceptance)
#   make unit | integration | functional | e2e | acceptance
#   make unit_quark  unit_regfile  unit_multidrop  unit_uart  integration_isa ...
#   make acceptance T=3     # solo la prueba 3 del nivel
#   make wave F=results/standard/integration/01_*.fst   # abre GTKWave con test_femto.gtkw
#   make report | clean      JOBS=4 para paralelizar

SRC      ?= $(abspath ../src)
PROFILE  ?= standard
RES      ?= results/$(PROFILE)
JOBS     ?= 1
IVERILOG ?= iverilog
VVP      ?= vvp
GTKWAVE  ?= gtkwave
IVFLAGS  ?= -g2012 -DSIM -Wno-timescale -I lib

# --- fuentes del diseno (igual que el Makefile de VLSI: lista OBJS) ---
OBJS      = $(SRC)/femto.v $(SRC)/femtorv32_quark.v $(SRC)/femto_regfile_sram.v \
            $(SRC)/perip_uart.v $(SRC)/uart.v $(SRC)/MappedSPIMultidrop.v \
            $(abspath ../macros/sky130_sram_32x32_1rw1r.v)
# --- modelos de simulacion (procedencia: lib/models/README.md) ---
SIM_OBJS  = lib/models/spiflash.v lib/models/uart_mon.v lib/spi_bus_mon.v fpga/fpga_models.v

LEVELS = unit_quark unit_regfile unit_multidrop unit_uart integration_soc integration_isa functional e2e acceptance
unit_quark_TB       = unit/tb_unit_quark.v
unit_regfile_TB     = unit/tb_unit_regfile.v
unit_multidrop_TB   = unit/tb_unit_multidrop.v
unit_uart_TB        = unit/tb_unit_uart.v
integration_soc_TB  = integration/tb_integration.v
integration_isa_TB  = integration/tb_integration_isa.v
functional_TB       = functional/tb_functional.v
e2e_TB              = e2e/tb_e2e.v
acceptance_TB       = acceptance/tb_acceptance.v
# el DUT de las pruebas unitarias no es el SoC completo
unit_quark_SRC      = $(SRC)/femtorv32_quark.v $(SRC)/femto_regfile_sram.v $(abspath ../macros/sky130_sram_32x32_1rw1r.v)
unit_regfile_SRC    = $(SRC)/femto_regfile_sram.v $(abspath ../macros/sky130_sram_32x32_1rw1r.v)
unit_multidrop_SRC  = $(SRC)/MappedSPIMultidrop.v
unit_uart_SRC       = $(SRC)/perip_uart.v $(SRC)/uart.v
unit_multidrop_MOD  = lib/models/spiflash.v lib/spi_bus_mon.v fpga/fpga_models.v
unit_quark_MOD      =
unit_regfile_MOD    =
unit_uart_MOD       =

.PHONY: all unit integration functional e2e acceptance report clean wave list $(LEVELS)
all: unit integration functional e2e acceptance report
unit: unit_quark unit_regfile unit_multidrop unit_uart
integration: integration_soc integration_isa

define LEVEL_RULE
$(1): sim_build/$(1).vvp
	@VVP=$$(VVP) sh tools/run_level.sh $$< $$(RES)/$(1) $$(JOBS) $$(T)
endef
$(foreach l,$(LEVELS),$(eval $(call LEVEL_RULE,$(l))))

# compilacion: un .vvp por nivel
SOC_LEVELS = integration_soc integration_isa functional e2e acceptance
define BUILD_SOC
sim_build/$(1).vvp: $$($(1)_TB) $$(OBJS) $$(SIM_OBJS) $$(wildcard lib/*.vh)
	@mkdir -p sim_build
	$$(IVERILOG) $$(IVFLAGS) -s femto_TB -o $$@ $$($(1)_TB) $$(OBJS) $$(SIM_OBJS)
endef
$(foreach l,$(SOC_LEVELS),$(eval $(call BUILD_SOC,$(l))))
define BUILD_UNIT
sim_build/$(1).vvp: $$($(1)_TB) $$($(1)_SRC) $$($(1)_MOD) $$(wildcard lib/*.vh)
	@mkdir -p sim_build
	$$(IVERILOG) $$(IVFLAGS) -s femto_TB -o $$@ $$($(1)_TB) $$($(1)_SRC) $$($(1)_MOD)
endef
$(foreach l,unit_quark unit_regfile unit_multidrop unit_uart,$(eval $(call BUILD_UNIT,$(l))))

report:
	@sh tools/report.sh $(RES)

wave:
	$(GTKWAVE) $(F) test_femto.gtkw

list:
	@for l in $(LEVELS); do echo "== $$l"; $(VVP) sim_build/$$l.vvp +LIST 2>/dev/null | awk '/^[0-9]+ /'; done

clean:
	rm -rf sim_build results *.vcd *.fst
