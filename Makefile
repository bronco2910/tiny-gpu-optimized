.PHONY: test compile test_warp_scheduler test_divergence_stack

export LIBPYTHON_LOC=$(shell cocotb-config --libpython)
export PYGPI_PYTHON_BIN=$(shell cocotb-config --python-bin)
WARP_SIZE ?= 2

test:
	$(MAKE) test_matadd
	$(MAKE) test_matmul
	$(MAKE) test_partial_warps
	$(MAKE) test_divergence
	$(MAKE) test_divergence_nested WARP_SIZE=4
	$(MAKE) test_coalescing
	$(MAKE) test_warp_scheduler
	$(MAKE) test_divergence_stack

build:
	mkdir -p build

test_%:
	make compile
	iverilog -o build/sim.vvp -s gpu -g2012 -Pgpu.WARP_SIZE=$(WARP_SIZE) build/gpu.v
	PYGPI_PYTHON_BIN="$(PYGPI_PYTHON_BIN)" COCOTB_TEST_MODULES=test.test_$* vvp -M "$$(cocotb-config --lib-dir)" -m libcocotbvpi_icarus build/sim.vvp

compile: build
	make compile_alu
	sv2v -I src/* -w build/gpu.v
	echo "" >> build/gpu.v
	cat build/alu.v >> build/gpu.v
	echo '`timescale 1ns/1ns' > build/temp.v
	cat build/gpu.v >> build/temp.v
	mv build/temp.v build/gpu.v

compile_%: build
	sv2v -w build/$*.v src/$*.sv

test_warp_scheduler: build
	iverilog -g2012 -s tb_warp_scheduler -o build/warp_scheduler_tb.vvp src/warp_scheduler.sv test/rtl/tb_warp_scheduler.sv
	vvp build/warp_scheduler_tb.vvp

test_divergence_stack: build
	iverilog -g2012 -s tb_divergence_stack -o build/divergence_stack_tb.vvp src/branch_divergence_stack.v test/rtl/tb_divergence_stack.sv
	vvp build/divergence_stack_tb.vvp

# TODO: Get gtkwave visualizaiton

show_%: %.vcd %.gtkw
	gtkwave $^
