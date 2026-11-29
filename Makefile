# RV32I 5-stage pipeline: simulation, UVM verification and FPGA synthesis.
# Run `make help` for the list of targets.

# SIM: simulator for `make test` (icarus or verilator)
# RANDOM: number of random programs in `make test`
# TEST: directed test for `make wave` (tests/<TEST>.S)
SIM    ?= icarus
RANDOM ?= 20
TEST   ?= hazards

.DEFAULT_GOAL := test

RTL = rtl/rv_pkg.sv rtl/rv_alu.sv rtl/rv_regfile.sv rtl/rv_decoder.sv \
      rtl/rv_forward_unit.sv rtl/rv_hazard_unit.sv rtl/rv_branch_unit.sv \
      rtl/rv_core.sv rtl/rv_imem.sv rtl/rv_dmem.sv rtl/rv_soc.sv

.PHONY: help test regress lint wave clean

help:
	@echo "Quick flow (Python ISS, Icarus or Verilator)"
	@echo "  make test [SIM=verilator] [RANDOM=n]  directed + random programs vs the ISS"
	@echo "  make regress                         Verilator, 500 random programs"
	@echo "  make wave TEST=branches              one directed test with build/wave/wave.vcd"
	@echo "  make lint                            verilator -Wall on the RTL"
	@echo "UVM flow (Verilator + UVM, Spike optional; see docs/verification.md)"
	@echo "  make uvm [UVM_TEST=..] [SEED=n]      one UVM test"
	@echo "  make uvm-regress [NSEEDS=n]          all UVM tests x seeds + merged coverage"
	@echo "  make uvm-cov                         re-print coverage of the last regression"
	@echo "FPGA flow (OSS CAD Suite; see docs/fpga.md)"
	@echo "  make syn | pnr | gatesim             synthesize, place and route, gate-level sim"
	@echo "  make clean                           remove build/, logs/, cov/"

# Directed tests + RANDOM random tests, each compared against the ISS
test:
	python3 sw/regress.py --sim $(strip $(SIM)) --random $(RANDOM)

regress:
	python3 sw/regress.py --sim verilator --random 500

lint:
	verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY --top-module rv_soc $(RTL)

# Run one directed test with waveform dump: make wave TEST=branches
wave:
	mkdir -p build/wave
	python3 sw/rvasm.py tests/$(TEST).S -o build/wave/$(TEST).hex -l build/wave/$(TEST).lst
	iverilog -g2012 -o build/wave/sim.vvp $(RTL) tb/tb_rv_soc.sv
	cd build/wave && vvp -n sim.vvp +HEX=$(TEST).hex +TRACE=$(TEST).trace +VCD
	@echo "waves: build/wave/wave.vcd   trace: build/wave/$(TEST).trace"

clean:
	rm -rf build logs cov

# -----------------------------------------------------------------------------
# UVM testbench (Verilator + UVM 1800.2); see docs/verification.md
#
#   make uvm                                  rv_random_test, seed 1
#   make uvm UVM_TEST=rv_hazard_test SEED=7   any test, any seed
#   make uvm UVM_TEST=rv_hex_test HEX_TEST=branches
#   make uvm WAVES=1 VERBOSITY=UVM_HIGH       waves.fst + every retirement
#   make uvm-regress NSEEDS=50                all tests x seeds + merged coverage
#   make uvm REF=spike                        compare against Spike only
#   make uvm SPIKE=0                          build without Spike co-simulation
# -----------------------------------------------------------------------------
UVM_HOME   ?= $(HOME)/eda/uvm-verilator
MACOS_SHIM ?= $(HOME)/eda/macos-shim
BREW       := $(shell brew --prefix 2>/dev/null)

UVM_TEST   ?= rv_random_test
HEX_TEST   ?= hazards
SEED       ?= 1
VERBOSITY  ?= UVM_LOW
WAVES      ?= 0
NSEEDS     ?= 20
REF        ?=

# Spike co-simulation: on when Spike is installed under SPIKE_HOME
SPIKE_HOME ?= $(HOME)/eda/spike
ifneq ($(wildcard $(SPIKE_HOME)/lib/libriscv.so),)
SPIKE      ?= 1
else
SPIKE      ?= 0
endif

UVM_TESTS  = rv_random_test rv_hazard_test rv_branch_test rv_mem_test
HEX_TESTS  = $(basename $(notdir $(wildcard tests/*.S)))

# GNU make (used by Verilator) cannot build in a directory whose path has spaces
# (one object directory per SPIKE setting, so switching it rebuilds)
ifeq ($(words $(CURDIR)),1)
UVM_OBJ    ?= build/uvm_obj_spike$(SPIKE)
else
UVM_OBJ    ?= /tmp/rv5_uvm_obj_$(shell echo "$(CURDIR)" | shasum | cut -c1-8)_spike$(SPIKE)
endif
UVM_SIM    = $(UVM_OBJ)/sim

UVM_VFLAGS = --binary --timing --vpi --assert -j 0 \
             --trace-fst --trace-structs \
             --timescale 1ns/1ps \
             -Wno-fatal -Wno-lint -Wno-style \
             -CFLAGS "-Wno-unknown-warning-option -I$(MACOS_SHIM) -I$(BREW)/include" \
             -LDFLAGS "-L$(BREW)/lib -llz4 -lz" \
             +incdir+$(UVM_HOME)/src +incdir+uvm \
             --top-module tb_top -Mdir $(UVM_OBJ) -o sim

UVM_SRCS   = $(UVM_HOME)/src/uvm_pkg.sv $(UVM_HOME)/src/dpi/uvm_dpi.cc
ifeq ($(SPIKE),1)
UVM_SRCS   += $(CURDIR)/uvm/cosim/rv_spike_dpi.cc
UVM_VFLAGS += +define+RV_SPIKE -CFLAGS "-I$(SPIKE_HOME)/include" \
              -LDFLAGS "-L$(SPIKE_HOME)/lib -Wl,-rpath,$(SPIKE_HOME)/lib -lriscv"
endif
UVM_TB     = uvm/rv_if.sv uvm/rv_uvm_pkg.sv uvm/tb_top.sv

UVM_RUNFLAGS = +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) +UVM_NO_RELNOTES \
               +verilator+seed+$(SEED)
ifeq ($(UVM_TEST),rv_hex_test)
UVM_RUNFLAGS += +HEX=build/hex/$(HEX_TEST).hex
endif
ifeq ($(WAVES),1)
UVM_RUNFLAGS += +WAVES
endif
ifneq ($(REF),)
UVM_RUNFLAGS += +REF=$(REF)
endif

.PHONY: uvm uvm-build uvm-regress uvm-cov hex

uvm-build: $(UVM_SIM)
$(UVM_SIM): $(RTL) $(wildcard uvm/*.sv uvm/cosim/*.cc)
	@mkdir -p $(UVM_OBJ)
	verilator $(UVM_VFLAGS) $(UVM_SRCS) $(RTL) $(UVM_TB)

hex:
	@mkdir -p build/hex
	@for t in $(HEX_TESTS); do python3 sw/rvasm.py tests/$$t.S -o build/hex/$$t.hex || exit 1; done

uvm: $(UVM_SIM) hex
	$(UVM_SIM) $(UVM_RUNFLAGS)

uvm-regress: $(UVM_SIM) hex
	SIM=$(UVM_SIM) scripts/uvm_regress.sh $(NSEEDS) "$(UVM_TESTS)" "$(HEX_TESTS)"

uvm-cov:
	python3 scripts/cov_merge.py cov/*.cov

# -----------------------------------------------------------------------------
# FPGA synthesis: Lattice ECP5 with Yosys (slang SystemVerilog front end) and
# nextpnr, from YosysHQ OSS CAD Suite. Synthesizes rv_core alone (memories are
# RAM blocks outside the core).
#
#   make syn                     synthesize, print cell counts
#   make pnr                     place and route over PNR_SEEDS seeds, print Fmax
#   make gatesim                 simulate the ECP5 netlist against the ISS
#   make pnr FREQ=60 ECP5_DEV=85k
# -----------------------------------------------------------------------------
OSS_CAD    ?= $(HOME)/eda/oss-cad-suite
YOSYS      ?= $(OSS_CAD)/bin/yosys
NEXTPNR    ?= $(OSS_CAD)/bin/nextpnr-ecp5
ECP5_DEV   ?= 25k
ECP5_PKG   ?= CABGA381
ECP5_SPEED ?= 6
FREQ       ?= 50
PNR_SEEDS  ?= 8

SYN_DIR     = build/syn
SYN_RTL     = $(filter-out rtl/rv_imem.sv rtl/rv_dmem.sv rtl/rv_soc.sv,$(RTL))
CELLS_SIM   = $(OSS_CAD)/share/yosys/ecp5/cells_sim.v

.PHONY: syn pnr gatesim

syn: $(SYN_DIR)/rv_core_fpga.json
$(SYN_DIR)/rv_core_fpga.json: $(SYN_RTL) syn/rv_core_fpga.sv
	@mkdir -p $(SYN_DIR)
	$(YOSYS) -m slang -q -l $(SYN_DIR)/yosys.log \
	  -p "read_slang $(SYN_RTL) syn/rv_core_fpga.sv --top rv_core_fpga" \
	  -p "synth_ecp5 -top rv_core_fpga -json $@" \
	  -p "tee -q -o $(SYN_DIR)/cells.txt stat"
	@sed -n '/cells$$/,/^ *$$/p' $(SYN_DIR)/cells.txt

pnr: $(SYN_DIR)/rv_core_fpga.json
	syn/pnr_sweep.sh $(NEXTPNR) $< $(SYN_DIR) $(ECP5_DEV) $(ECP5_PKG) $(ECP5_SPEED) $(FREQ) $(PNR_SEEDS)

# rv_core with all ports (the trace port drives the comparison), mapped to
# ECP5 cells and written back out as Verilog for simulation
$(SYN_DIR)/rv_core_ecp5.v: $(SYN_RTL)
	@mkdir -p $(SYN_DIR)
	$(YOSYS) -m slang -q -l $(SYN_DIR)/yosys_gate.log \
	  -p "read_slang $(SYN_RTL) --top rv_core" \
	  -p "synth_ecp5 -top rv_core" \
	  -p "write_verilog -noattr $@"

gatesim: $(SYN_DIR)/rv_core_ecp5.v
	python3 sw/regress.py --sim icarus --gate $< --gate-lib $(CELLS_SIM) --random $(RANDOM)
