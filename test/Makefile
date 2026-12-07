# SPDX-License-Identifier: Apache-2.0
# Suite de verificacion femto_UN: cocotb (estimulo, lectura de registros / senales y assert) + banco Verilog nativo
# (modelos de flash QSPI, SPI RAM, UART y monitor del bus: tb/, procedencia y licencias en tb/models/README.md).
#   make unit | integration | functional | e2e | acceptance | all        (por defecto: acceptance, lo que corre el CI)
#   make unit-quark | unit-regfile | unit-regfile-cells | unit-regfile-flop | unit-multidrop | unit-uart | unit-ram | integration-isa
#   make acceptance T=req05        # solo las pruebas cuyo nombre case con la expresion regular T
#   make wave F=results/standard/acceptance/05_test_req05a_....fst        # GTKWave con test_femto.gtkw
#   make native                    # ademas existen testbenches Verilog autonomos (Makefile.native), sin cocotb
#   JOBS=4 paraleliza las pruebas de un nivel (cada una es una simulacion independiente).
.DEFAULT_GOAL := acceptance
SRC      ?= $(abspath $(CURDIR)/../src)
PROFILE  ?= standard
JOBS     ?= 1
GTKWAVE  ?= gtkwave
export PATH := $(HOME)/opt/iverilog-12/bin:$(PATH)
export PYTHONPATH := $(CURDIR):$(CURDIR)/unit:$(CURDIR)/integration:$(CURDIR)/functional:$(CURDIR)/e2e:$(CURDIR)/acceptance:$(CURDIR)/tools
MACROS   = $(abspath $(SRC)/../open_ram/macros)
RF_SRC   = $(SRC)/femto_regfile_latch.v
RF_MODELS = $(CURDIR)/tb/models/sky130_rf_cells.v   # modelos funcionales de dlclkp/dlxtp (solo variante de celdas)
MINI_SRC = $(SRC)/femto_miniram.v $(SRC)/femto_stackram.v $(MACROS)/sky130_sram_miniram_32x32.v $(MACROS)/sky130_sram_stack_32x32.v
SOC_SRC  = $(SRC)/femto.v $(SRC)/femtorv32_quark.v $(RF_SRC) $(MINI_SRC) $(SRC)/perip_uart.v $(SRC)/uart.v $(SRC)/MappedSPIMultidrop.v
# modelos Verilog del entorno (flash QSPI PicoSoC, SPI RAM, monitor UART PicoSoC, observador del bus)
MODELS   = $(CURDIR)/tb/models/spiflash.v $(CURDIR)/tb/models/uart_mon.v $(CURDIR)/tb/spi_bus_mon.v $(CURDIR)/fpga/fpga_models.v
SOC_BASE = $(SOC_SRC) $(MODELS)
RES      = $(CURDIR)/results/$(PROFILE)
DUMP     = $(CURDIR)/tb/fst_dump.v
INC      = -I $(CURDIR)/tb -DBENCH_COCOTB -DFEMTO_MINI_STACK -DFEMTO_RF_LATCH_BEHAV

# $(call RUN,nivel,toplevel,modulo_python,fuentes,args-extra)
define RUN
@mkdir -p $(RES)
SIM_BUILD=sim_build/$(1) TOPLEVEL=$(2) COCOTB_TEST_MODULES=$(3) VERILOG_SOURCES="$(4)" COMPILE_ARGS="$(5)" \
  $(MAKE) -f Makefile.sim sim_build/$(1)/sim.vvp
SIM_BUILD=sim_build/$(1) TOPLEVEL=$(2) COCOTB_TEST_MODULES=$(3) VERILOG_SOURCES="$(4)" COMPILE_ARGS="$(5)" \
  MAKE_SIM="$(MAKE) -f Makefile.sim FST=-fst" sh tools/run_cocotb_level.sh $(1) $(CURDIR)/$(6) $(RES) $(JOBS) "$(T)"
endef

.PHONY: all unit unit-quark unit-regfile unit-regfile-cells unit-regfile-flop unit-regfile-bram unit-regfile-equiv unit-multidrop unit-uart unit-ram integration integration-soc integration-isa functional e2e acceptance clean report wave native
all: unit integration functional e2e acceptance report
unit: unit-quark unit-regfile unit-regfile-cells unit-regfile-flop unit-regfile-bram unit-regfile-equiv unit-multidrop unit-uart unit-ram
integration: integration-soc integration-isa
unit-quark:      ; $(call RUN,unit_quark,femto_TB,test_unit_quark,$(SRC)/femtorv32_quark.v $(RF_SRC) $(CURDIR)/unit/tb_unit_quark.v,$(INC),unit/test_unit_quark.py)
unit-regfile:    ; $(call RUN,unit_regfile,femto_regfile_latch,test_unit_regfile,$(RF_SRC) $(DUMP),-DTOP=femto_regfile_latch -DFEMTO_RF_LATCH_BEHAV -s fst_dump,unit/test_unit_regfile.py)
unit-regfile-cells: ; $(call RUN,unit_regfile_cells,femto_regfile_latch,test_unit_regfile,$(RF_SRC) $(RF_MODELS) $(DUMP),-DTOP=femto_regfile_latch -s fst_dump,unit/test_unit_regfile.py)
unit-regfile-bram:  ; $(call RUN,unit_regfile_bram,femto_regfile_latch,test_unit_regfile,$(RF_SRC) $(DUMP),-DTOP=femto_regfile_latch -DFEMTO_RF_BRAM -s fst_dump,unit/test_unit_regfile.py)
unit-regfile-flop:  ; $(call RUN,unit_regfile_flop,femto_regfile_latch,test_unit_regfile,$(RF_SRC) $(DUMP),-DTOP=femto_regfile_latch -DFEMTO_RF_FLOP -s fst_dump,unit/test_unit_regfile.py)
# Equivalencia de las 4 variantes (celdas sky130 / latch comportamental / flops / RAM FPGA): mismo estimulo, mismos datos.
unit-regfile-equiv:
	@mkdir -p $(RES)/regfile_equiv && cd $(RES)/regfile_equiv && \
	for v in cells behav flop bram; do \
	  case $$v in cells) D="";; behav) D=-DFEMTO_RF_LATCH_BEHAV;; flop) D=-DFEMTO_RF_FLOP;; bram) D=-DFEMTO_RF_BRAM;; esac; \
	  M=""; [ $$v = cells ] && M=$(RF_MODELS); \
	  iverilog -g2012 $$D -o $$v.vvp $(RF_SRC) $$M $(CURDIR)/unit/tb_regfile_equiv.v && vvp -n $$v.vvp | tee $$v.out | grep -E "REGFILE_EQUIV|ERROR" && mv equiv.log $$v.log || exit 1; \
	done; cmp cells.log behav.log && cmp cells.log flop.log && cmp cells.log bram.log && echo "unit-regfile-equiv: las 4 variantes dan datos IDENTICOS" || exit 1
unit-multidrop:  ; $(call RUN,unit_multidrop,femto_TB,test_unit_multidrop,$(SRC)/MappedSPIMultidrop.v $(MODELS) $(CURDIR)/tb/femto_TB_multidrop.v,,unit/test_unit_multidrop.py)
unit-uart:       ; $(call RUN,unit_uart,peripheral_uart,test_unit_uart,$(SRC)/perip_uart.v $(SRC)/uart.v $(DUMP),-DTOP=peripheral_uart -s fst_dump,unit/test_unit_uart.py)
unit-ram:        ; $(call RUN,unit_ram,tb_ram,test_unit_ram,$(MINI_SRC) $(CURDIR)/unit/tb_ram.v $(DUMP),-DTOP=tb_ram -s fst_dump,unit/test_unit_ram.py)
integration-soc: ; $(call RUN,integration,femto_TB,test_integration,$(SOC_BASE) $(CURDIR)/integration/tb_integration.v,$(INC),integration/test_integration.py)
integration-isa: ; $(call RUN,integration_isa,femto_TB,test_integration_isa,$(SOC_BASE) $(CURDIR)/integration/tb_integration_isa.v,$(INC),integration/test_integration_isa.py)
functional:      ; $(call RUN,functional,femto_TB,test_functional,$(SOC_BASE) $(CURDIR)/functional/tb_functional.v,$(INC),functional/test_functional.py)
e2e:             ; $(call RUN,e2e,femto_TB,test_e2e,$(SOC_BASE) $(CURDIR)/e2e/tb_e2e.v,$(INC),e2e/test_e2e.py)
acceptance:      ; $(call RUN,acceptance,femto_TB,test_acceptance,$(SOC_BASE) $(CURDIR)/acceptance/tb_acceptance.v,$(INC),acceptance/test_acceptance.py)
report:          ; python3 tools/report_cocotb.py $(RES)
wave:            ; $(GTKWAVE) $(F) test_femto.gtkw
native:          ; $(MAKE) -f Makefile.native $(filter-out native,$(MAKECMDGOALS))
clean:           ; rm -rf sim_build __pycache__ */__pycache__ results
