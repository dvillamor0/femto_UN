export PATH := $(HOME)/opt/iverilog-12/bin:$(PATH)

TT_TOOLS = tt
TT_TOOL = $(TT_TOOLS)/tt_tool.py
PDK_ROOT ?= $(HOME)/.volare
PDK ?= sky130A
IMAGE = localhost/femto-librelane:2.4.2
PROJECT_ROOT = $(CURDIR)

.PHONY: all user-config harden submission clean test ram ram-setup ram-build version fpga-synth fpga-pnr fpga-bit fpga-bit-gl fpga-prog fpga-prog-gl fpga-flash fpga-flash-gl fpga-fw fpga-clean

all: user-config harden submission

user-config:
	podman run --rm \
		-v "$(PROJECT_ROOT):/work:Z" \
		-v "$(PDK_ROOT):/pdk:ro" \
		-e PDK_ROOT=/pdk -e PDK="$(PDK)" \
		-e HOME=/tmp/container-home \
		-w /work "$(IMAGE)" \
		python3 $(TT_TOOL) --create-user-config --no-docker

harden:
	podman run --rm \
		-v "$(PROJECT_ROOT):/work:Z" \
		-v "$(PDK_ROOT):/pdk:ro" \
		-e PDK_ROOT=/pdk -e PDK="$(PDK)" \
		-e HOME=/tmp/container-home \
		-w /work "$(IMAGE)" \
		python3 $(TT_TOOL) --harden --no-docker

submission:
	podman run --rm \
		-v "$(PROJECT_ROOT):/work:Z" \
		-v "$(PDK_ROOT):/pdk:ro" \
		-e PDK_ROOT=/pdk -e PDK="$(PDK)" \
		-e HOME=/tmp/container-home \
		-w /work "$(IMAGE)" \
		python3 $(TT_TOOL) --create-tt-submission --no-docker
	cp ./tt_submission/tt_um_femto.v .

clean: fpga-clean
	rm -rf ./runs ./tt-submission

# ---------------------------------------------------------------------------
# Macros OpenRAM (todo dentro de podman, con la misma imagen que TT; sin nix):
#   make ram-setup                  -> una vez: venv de OpenRAM + celdas SRAM sky130 (requiere git y make en el host)
#   make ram                        -> las tres macros
#   make ram ramreg                 -> banco de registros (1RW1R)
#   make ram ramstack miniram       -> cualquier combinacion de ramreg|ramstack|miniram
# Resultado: .v/.lef/.gds/.lib en open_ram/macros/ (el .v reemplaza al modelo de sustitucion).
#
# El submodulo openram/ NO se modifica: ram-setup lo copia a build/openram-src y es la copia
# la que recibe las bibliotecas de celdas (sky130-install escribe dentro del arbol de OpenRAM).
# ramreg/ramstack/miniram no son targets reales: `%: @:` se los traga, igual que en `make test <modulo>`.
# ---------------------------------------------------------------------------
OPENRAM_DIR   ?= $(CURDIR)/openram
OPENRAM_WORK  ?= $(CURDIR)/build/openram-src
OPENRAM_VENV  ?= $(CURDIR)/build/openram-venv
OPENRAM_PDK   ?= $(CURDIR)/build/openram-pdk
RAM_BUILD     ?= $(CURDIR)/build/openram
RAM_MACROS    ?= $(CURDIR)/open_ram/macros
RAM_ALL        = ramreg ramstack miniram
RAM_CFG_ramreg   = sram_32x32_1rw1r_config.py
RAM_OUT_ramreg   = sky130_sram_32x32_1rw1r
RAM_CFG_ramstack = sram_stackram_config.py
RAM_OUT_ramstack = sky130_sram_stack_32x32
RAM_CFG_miniram  = sram_miniram_config.py
RAM_OUT_miniram  = sky130_sram_miniram_32x32

ram:
	$(MAKE) ram-build RAMS="$(or $(filter-out ram,$(MAKECMDGOALS)),$(RAM_ALL))"

ram-setup:
	@test -f "$(OPENRAM_DIR)/sram_compiler.py" || git submodule update --init openram
	@mkdir -p "$(CURDIR)/build" "$(OPENRAM_PDK)"
	rm -rf "$(OPENRAM_WORK)"
	mkdir -p "$(OPENRAM_WORK)"
	cd "$(OPENRAM_DIR)" && tar --exclude=.git -cf - . | tar -xf - -C "$(OPENRAM_WORK)"
	@# 1) venv de Python con la misma version que usara la generacion (la imagen no trae make).
	podman run --rm --network=host \
		-v "$(PROJECT_ROOT):/work:Z" \
		-e HOME=/tmp/container-home \
		-w /work "$(IMAGE)" \
		bash -c "set -e; \
			if [ ! -x /work/build/openram-venv/bin/python3 ]; then \
				python3 -m venv --system-site-packages /work/build/openram-venv; \
			fi; \
			/work/build/openram-venv/bin/pip install numpy scipy scikit-learn coverage python-subunit unittest2"
	@# 2) bibliotecas de celdas SRAM de sky130 en la COPIA de OpenRAM (en el host: necesita make y git).
	@#    No se usa el target sky130-pdk (ciel): no se toca $(PDK_ROOT). El sky130A de TT se enlaza (solo lectura)
	@#    porque sky130-install lo comprueba y de ahi toma el .magicrc.
	ln -sfn "$(PDK_ROOT)/$(PDK)" "$(OPENRAM_PDK)/sky130A"
	$(MAKE) -C "$(OPENRAM_WORK)" NIX_BIN= PDK_ROOT="$(OPENRAM_PDK)" SKY130_PDK="$(PDK_ROOT)/$(PDK)" \
		"$(OPENRAM_PDK)/skywater-pdk" sky130-install

define NL


endef

define RAM_RECIPE
	@echo "==> OpenRAM: $(1) ($(RAM_OUT_$(1)))"
	@test -d "$(OPENRAM_VENV)/bin" -a -d "$(OPENRAM_WORK)/technology/sky130/gds_lib" || { echo "Falta el entorno de OpenRAM. Ejecuta primero: make ram-setup"; exit 1; }
	@mkdir -p "$(RAM_BUILD)/$(1)" "$(RAM_MACROS)"
	podman run --rm --network=none \
		-v "$(PROJECT_ROOT):/work:Z" \
		-v "$(PDK_ROOT):/pdk:ro" \
		-e PDK_ROOT=/pdk -e PDKPATH=/pdk/$(PDK) -e HOME=/tmp/container-home \
		-e PYTHONDONTWRITEBYTECODE=1 \
		-e OPENRAM_HOME=/work/build/openram-src/compiler \
		-e OPENRAM_TECH=/work/build/openram-src/technology \
		-w /work/build/openram/$(1) "$(IMAGE)" \
		bash -c 'export PATH="/work/build/openram-venv/bin:$$PATH" PYTHONPATH="/work/build/openram-src/compiler:$${PYTHONPATH:-}"; exec python3 /work/build/openram-src/sram_compiler.py /work/open_ram/$(RAM_CFG_$(1))'
	cp $(RAM_BUILD)/$(1)/macro_$(RAM_OUT_$(1))/$(RAM_OUT_$(1)).v \
	   $(RAM_BUILD)/$(1)/macro_$(RAM_OUT_$(1))/$(RAM_OUT_$(1)).lef \
	   $(RAM_BUILD)/$(1)/macro_$(RAM_OUT_$(1))/$(RAM_OUT_$(1)).gds \
	   $(RAM_BUILD)/$(1)/macro_$(RAM_OUT_$(1))/$(RAM_OUT_$(1))_TT_1p8V_25C.lib $(RAM_MACROS)/
endef

ram-build:
	$(if $(filter-out $(RAM_ALL),$(RAMS)),$(error macro desconocida: $(filter-out $(RAM_ALL),$(RAMS)); usar: $(RAM_ALL)))
	$(foreach r,$(RAMS),$(call RAM_RECIPE,$(r))$(NL))

.PHONY: test

test:
	$(MAKE) -C test $(filter-out test,$(MAKECMDGOALS))

%:
	@:

version:
	which iverilog
	iverilog -V | head -n 1
	which vvp
	vvp -V | head -n 1

# ----------------------------------------------------------------------------
# FPGA: Colorlight i9 v7.2 (Lattice ECP5 LFE5U-45F-6BG381C)
#
# Dos orígenes del diseño (mismo wrapper config/top_fpga.v, sin tocar tt_um_femto):
#   RTL        make fpga-bit      -> src/femto.v y compañia           build/fpga_rtl/
#   NETLIST    make fpga-bit-gl   -> ./tt_um_femto.v (generado por TT)  build/fpga_gl/
#
#   make fpga-prog[-gl]   carga el bitstream en SRAM (volatil, se pierde al apagar)
#   make fpga-flash[-gl]  graba el bitstream en la W25Q64 (offset 0, persistente)
#   make fpga-fw FW=x.bin graba el firmware en la W25Q64 en FW_OFFSET (0x400000)
#
# Variables:
#   FW_OFFSET=0x400000 | 0   0 => firmware en el offset 0 (el bitstream se carga solo por JTAG)
#   LED_ACTIVE_HIGH=1        el LED de L2 enciende con nivel alto (por defecto, activo en bajo)
#   NETLIST=ruta.v           netlist alterna (por defecto ./tt_um_femto.v)
#   FPGA_CABLE=<cable>       p. ej. ft232, ft2232, digilent... (por defecto el de la placa: cmsisdap)
# Herramientas: yosys, nextpnr-ecp5, ecppack (prjtrellis), openFPGALoader.
# ----------------------------------------------------------------------------
FPGA_TOP     = top_fpga
FPGA_LPF     = config/colorlight_i9.lpf
FPGA_DEVICE  = --45k --package CABGA381 --speed 6
FPGA_FREQ    = 25
# El RTL tiene un lazo combinacional (MappedSPIMultidrop <-> CPU.writeBack/aluWr): sin
# --ignore-loops nextpnr aborta el analisis de timing.
FPGA_PNR_OPT = --ignore-loops
FPGA_BOARD   = colorlight-i9
FPGA_CABLE  ?=
FPGA_LOADER  = openFPGALoader -b $(FPGA_BOARD) $(if $(FPGA_CABLE),-c $(FPGA_CABLE))

# Diagnostico (ver config/top_fpga.v):
#   FPGA_DEBUG=1  baliza UART "D<S> <WORD> <CNT>" generada en la FPGA, independiente de la CPU
#   UART_SWAP=1   intercambia los pines de uart_tx / uart_rx (J17 <-> H18)
# Cada combinacion se compila en su propio directorio (build/fpga_rtl, _dbg, _swap, _dbg_swap)
FPGA_DEBUG  ?= 0
UART_SWAP   ?= 0
RTL_DIR      = build/fpga_rtl$(if $(filter 1,$(FPGA_DEBUG)),_dbg)$(if $(filter 1,$(UART_SWAP)),_swap)
RTL_LPF      = $(if $(filter 1,$(UART_SWAP)),$(RTL_DIR)/colorlight_i9_swap.lpf,$(FPGA_LPF))

FW_OFFSET   ?= 0x400000
LED_ACTIVE_HIGH ?= 0
NETLIST     ?= tt_um_femto.v
FW          ?= test/firmware/hello.bin

FPGA_DEFS    = -DFEMTO_MINI_STACK -DFEMTO_RF_BRAM $(if $(filter 0 0x0 0x00000000,$(FW_OFFSET)),-DFW_AT_ZERO) \
               $(if $(filter 1,$(LED_ACTIVE_HIGH)),-DLED_ACTIVE_HIGH) \
               $(if $(filter 1,$(FPGA_DEBUG)),-DFPGA_DEBUG)

# Fuentes comunes del wrapper
FPGA_WRAP    = config/top_fpga.v config/flash_qe_init.v

# RTL: el banco de registros usa latches sky130 en ASIC; en FPGA se compila la variante de RAM de la Lattice
# (-DFEMTO_RF_BRAM, mismos ciclos que la macro). Las macros mini RAM / RAM de pila se sustituyen por modelos sintetizables
# con la misma interfaz (config/*_fpga.v).
FPGA_RAM_FPGA = config/sky130_sram_32x32_1rw1r_fpga.v config/sky130_sram_miniram_32x32_fpga.v \
                config/sky130_sram_stack_32x32_fpga.v
FPGA_SRC_RTL = src/femto.v src/femtorv32_quark.v src/femto_regfile_latch.v \
               src/femto_miniram.v src/femto_stackram.v $(FPGA_RAM_FPGA) src/perip_uart.v src/uart.v \
               src/MappedSPIMultidrop.v $(FPGA_WRAP)
# NETLIST: celdas sky130 (modelos funcionales generados de la propia netlist) + la macro de la
# SRAM sustituida por el modelo FPGA (si la netlist la trae como caja negra).
FPGA_SRC_GL  = $(NETLIST) config/sky130_cells_fpga.v \
               $(FPGA_RAM_FPGA) $(FPGA_WRAP)

# $(call FPGA_RULES,dir,fuentes,defines-extra,opciones-synth_ecp5)
define FPGA_RULES
$(1)/$(FPGA_TOP).json: $(2) $(MAKEFILE_LIST)
	@mkdir -p $(1)
	yosys -q -l $(1)/yosys.log \
		-p "read_verilog -sv $(FPGA_DEFS) $(3) $(2); synth_ecp5 $(4) -top $(FPGA_TOP) -json $$@"

$(1)/$(FPGA_TOP).config: $(1)/$(FPGA_TOP).json $(5)
	nextpnr-ecp5 $(FPGA_DEVICE) --freq $(FPGA_FREQ) $(FPGA_PNR_OPT) \
		--json $$< --lpf $(5) --textcfg $$@ --log $(1)/nextpnr.log

$(1)/$(FPGA_TOP).bit: $(1)/$(FPGA_TOP).config
	ecppack --compress $$< $$@
endef

# FLASH_1BIT=1 (por defecto en Colorlight i9 v7.2): WP#(IO2)/HOLD#(IO3) de la W25Q64 no llegan
# al ECP5, asi que MappedSPIMultidrop lee la flash en modo SPI 1-bit (0x03). Con FLASH_1BIT=0 usa 0xEB (QSPI).
FLASH_1BIT ?= 1
$(RTL_DIR)/colorlight_i9_swap.lpf: $(FPGA_LPF)
	@mkdir -p $(RTL_DIR)
	sed -e 's/SITE "J17"/SITE "@@"/' -e 's/SITE "H18"/SITE "J17"/' -e 's/SITE "@@"/SITE "H18"/' $< > $@
$(eval $(call FPGA_RULES,$(RTL_DIR),$(FPGA_SRC_RTL),$(if $(filter 1,$(FLASH_1BIT)),-DFPGA_FLASH_1BIT),,$(RTL_LPF)))
# La netlist (puertas sky130) no cierra 25 MHz con el mapeo por defecto (21 MHz); con abc9 si (~25.7 MHz).
$(eval $(call FPGA_RULES,build/fpga_gl,$(FPGA_SRC_GL),,-abc9,$(FPGA_LPF)))

# Los modelos de celdas se regeneran si cambia la netlist
config/sky130_cells_fpga.v: $(NETLIST) tools/gen_sky130_cells.py
	python3 tools/gen_sky130_cells.py $(NETLIST) > $@

fpga-synth: $(RTL_DIR)/$(FPGA_TOP).json
fpga-pnr:   $(RTL_DIR)/$(FPGA_TOP).config
fpga-bit:   $(RTL_DIR)/$(FPGA_TOP).bit
fpga-bit-gl: build/fpga_gl/$(FPGA_TOP).bit

fpga-prog: $(RTL_DIR)/$(FPGA_TOP).bit
	$(FPGA_LOADER) $<
fpga-prog-gl: build/fpga_gl/$(FPGA_TOP).bit
	$(FPGA_LOADER) $<
fpga-flash: $(RTL_DIR)/$(FPGA_TOP).bit
	$(FPGA_LOADER) -f $<
fpga-flash-gl: build/fpga_gl/$(FPGA_TOP).bit
	$(FPGA_LOADER) -f $<

# Firmware (.bin crudo) -> W25Q64 en FW_OFFSET. No toca el bitstream (esta en 0..~0.4 MB).
fpga-fw:
	@test -f "$(FW)" || { echo "No existe FW=$(FW)"; exit 1; }
	$(FPGA_LOADER) -f --file-type raw --offset $(FW_OFFSET) --verify $(FW)

fpga-clean:
	rm -rf ./build ./abc.history
