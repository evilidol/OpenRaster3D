.PHONY: all golden test_golden demo_split cube_demo verilator_build test_rtl test_rtl_fault xsim_build test_xsim test_xsim_fault synth_core bit_hdmi bit_hdmi_ddr bit_gpu_720p clean help

CXX        ?= g++
CXXFLAGS   ?= -std=c++17 -O2 -Wall -Wextra -Werror
VERILATOR  ?= verilator
VIVADO_BIN ?= $(HOME)/software/2026.1/Vivado/bin
XVLOG      := $(VIVADO_BIN)/xvlog
XELAB      := $(VIVADO_BIN)/xelab
XSIM       := $(VIVADO_BIN)/xsim
BUILD_DIR  := build

RTL_SRCS := \
	rtl/frontend/cmd_parser.sv \
	rtl/rasterizer/edge_setup.sv \
	rtl/rasterizer/pixel_walker.sv \
	rtl/pixel/zbuffer_unit.sv \
	rtl/gpu_top.sv

help:
	@echo "OpenRaster3D Build Targets:"
	@echo "  make golden          - Build C++17 Golden Rasterizer ($(BUILD_DIR)/golden_rast)"
	@echo "  make test_golden     - Run hand-calculated Golden verification suite (local OK)"
	@echo "  make demo_split      - Run red/blue shared-edge + fault-injection + pixel trace demo"
	@echo "  make cube_demo       - Generate 3D cube binary command stream & Golden buffers"
	@echo "  make test_xsim       - Vivado xsim RTL vs Golden diff (split + cube + backpressure)"
	@echo "  make test_xsim_fault - Verify xsim catches RTL Top-Left fault injection"
	@echo "  make test_rtl        - Verilator RTL vs Golden diff (GitHub CI)"
	@echo "  make test_rtl_fault  - Verify Verilator catches RTL Top-Left fault injection"
	@echo "  make synth_core      - Vivado OOC synthesis check on xc7z045 (720p)"
	@echo "  make bit_gpu_720p    - Build full ZC706 720p60 Gouraud 3D GPU bitstream"
	@echo "  make clean           - Remove build artifacts (strictly inside $(BUILD_DIR)/)"

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

golden: $(BUILD_DIR)/golden_rast

$(BUILD_DIR)/golden_rast: sw/golden_sw_rast/rasterizer.hpp sw/golden_sw_rast/main.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -Isw/golden_sw_rast sw/golden_sw_rast/main.cpp -o $@

$(BUILD_DIR)/test_golden: sw/golden_sw_rast/rasterizer.hpp sw/golden_sw_rast/test_golden.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -Isw/golden_sw_rast sw/golden_sw_rast/test_golden.cpp -o $@

$(BUILD_DIR)/cube_demo: sw/golden_sw_rast/rasterizer.hpp sw/libopenraster/mini3d.hpp sw/demos/cube_demo.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -Isw/golden_sw_rast -Isw/libopenraster sw/demos/cube_demo.cpp -o $@

test_golden: $(BUILD_DIR)/test_golden
	./$(BUILD_DIR)/test_golden

demo_split: $(BUILD_DIR)/golden_rast
	./$(BUILD_DIR)/golden_rast --demo split --out $(BUILD_DIR)/split_ok --trace 32 32
	./$(BUILD_DIR)/golden_rast --demo split --bug-no-topleft --out $(BUILD_DIR)/split_bug --trace 32 32

cube_demo: $(BUILD_DIR)/cube_demo
	./$(BUILD_DIR)/cube_demo

# --- Vivado xsim RTL differential verification ---
xsim_build: $(RTL_SRCS) sim/xsim/tb_gpu_xsim.sv | $(BUILD_DIR)
	mkdir -p $(BUILD_DIR)/xsim
	$(XVLOG) --sv --work work --log $(BUILD_DIR)/xsim/xvlog.log \
		$(RTL_SRCS) sim/xsim/tb_gpu_xsim.sv
	$(XELAB) --debug off --log $(BUILD_DIR)/xsim/xelab.log \
		-s gpu_sim work.tb_gpu_xsim

test_xsim: test_golden demo_split cube_demo xsim_build
	$(XSIM) gpu_sim -R -log $(BUILD_DIR)/xsim/run_split.log     --testplusarg PREFIX=build/split_ok --testplusarg TRACE_X=32 --testplusarg TRACE_Y=32
	$(XSIM) gpu_sim -R -log $(BUILD_DIR)/xsim/run_split_bp.log  --testplusarg PREFIX=build/split_ok --testplusarg BACKPRESSURE=1
	$(XSIM) gpu_sim -R -log $(BUILD_DIR)/xsim/run_cube.log      --testplusarg PREFIX=build/cube
	$(XSIM) gpu_sim -R -log $(BUILD_DIR)/xsim/run_cube_bp.log   --testplusarg PREFIX=build/cube     --testplusarg BACKPRESSURE=1

test_xsim_fault: demo_split xsim_build
	@echo "Expecting xsim fatal mismatch when +RTL_BUG_NO_TOPLEFT=1 is injected:"
	@if $(XSIM) gpu_sim -R -log $(BUILD_DIR)/xsim/run_fault.log --testplusarg PREFIX=build/split_ok --testplusarg RTL_BUG_NO_TOPLEFT=1 --testplusarg TRACE_X=32 --testplusarg TRACE_Y=32 | grep -q "\[PASS\]"; then \
		echo "ERROR: Fault injection should have failed!"; exit 1; \
	else \
		echo "[PASS] xsim differential harness caught RTL shared-edge bug as expected."; \
	fi

# --- Vivado OOC Synthesis Check for XC7Z045 ---
synth_core: $(RTL_SRCS) boards/zc706/synth_core.tcl | $(BUILD_DIR)
	$(VIVADO_BIN)/vivado -mode batch -nojournal -nolog -source boards/zc706/synth_core.tcl
	@grep -E "Slice LUTs|Slice Registers|DSPs|Block RAM Tile|WNS" $(BUILD_DIR)/synth_core/util.rpt $(BUILD_DIR)/synth_core/timing.rpt || true

# --- ZC706 Phase 2 Step 1: ADV7511 720p60 Color-Bar Bitstream ---
bit_hdmi: boards/zc706/hdmi_colorbar/video_timing_720p.sv boards/zc706/hdmi_colorbar/zc706_hdmi_colorbar_top.sv boards/zc706/hdmi_colorbar/zc706_hdmi_colorbar.xdc boards/zc706/hdmi_colorbar/build_hdmi.tcl | $(BUILD_DIR)
	$(VIVADO_BIN)/vivado -mode batch -nojournal -nolog -source boards/zc706/hdmi_colorbar/build_hdmi.tcl

# --- ZC706 Phase 2 Step 2.2/2.3: MIG PL-DDR3 720p60 Scanout + VSYNC Swap Bitstream ---
bit_hdmi_ddr: boards/zc706/hdmi_ddr_scanout/ddr_pattern_writer.sv boards/zc706/hdmi_ddr_scanout/ddr_hdmi_scanout.sv boards/zc706/hdmi_ddr_scanout/zc706_hdmi_ddr_top.sv boards/zc706/hdmi_ddr_scanout/zc706_hdmi_ddr.xdc boards/zc706/hdmi_ddr_scanout/build_hdmi_ddr.tcl | $(BUILD_DIR)
	$(VIVADO_BIN)/vivado -mode batch -nojournal -nolog -source boards/zc706/hdmi_ddr_scanout/build_hdmi_ddr.tcl

# --- ZC706 Phase 2 Step 2.4/3.1: Full Native 720p60 Gouraud 3D GPU Bitstream ---
bit_gpu_720p: $(RTL_SRCS) boards/zc706/hdmi_ddr_scanout/ddr_hdmi_scanout.sv boards/zc706/gpu_hdmi_720p/gpu_ddr_bridge.sv boards/zc706/gpu_hdmi_720p/gpu_demo_feeder.sv boards/zc706/gpu_hdmi_720p/zc706_gpu_720p_top.sv boards/zc706/gpu_hdmi_720p/zc706_gpu_720p.xdc boards/zc706/gpu_hdmi_720p/build_gpu_720p.tcl boards/zc706/gpu_hdmi_720p/cube_720p_rom.mem | $(BUILD_DIR)
	$(VIVADO_BIN)/vivado -mode batch -nojournal -nolog -source boards/zc706/gpu_hdmi_720p/build_gpu_720p.tcl

# --- Verilator RTL differential verification (GitHub CI / open-source users) ---
verilator_build: $(RTL_SRCS) sim/verilator/tb_diff.cpp sw/golden_sw_rast/rasterizer.hpp | $(BUILD_DIR)
	$(VERILATOR) --cc --exe --build -j 0 --Wall \
		--top-module gpu_top \
		-Mdir $(BUILD_DIR)/obj_dir \
		-CFLAGS "-std=c++17 -O2 -I$(CURDIR)/sw/golden_sw_rast" \
		$(RTL_SRCS) $(CURDIR)/sim/verilator/tb_diff.cpp

test_rtl: verilator_build cube_demo
	./$(BUILD_DIR)/obj_dir/Vgpu_top --demo split
	./$(BUILD_DIR)/obj_dir/Vgpu_top --demo split --backpressure
	./$(BUILD_DIR)/obj_dir/Vgpu_top --cmd $(BUILD_DIR)/cube.cmd.bin
	./$(BUILD_DIR)/obj_dir/Vgpu_top --cmd $(BUILD_DIR)/cube.cmd.bin --backpressure

test_rtl_fault: verilator_build
	@echo "Expecting non-zero exit code when --rtl-bug-no-topleft is injected:"
	@if ./$(BUILD_DIR)/obj_dir/Vgpu_top --demo split --rtl-bug-no-topleft; then \
		echo "ERROR: Fault injection should have failed!"; exit 1; \
	else \
		echo "[PASS] Differential harness caught RTL shared-edge bug as expected."; \
	fi

clean:
	rm -rf $(BUILD_DIR) xsim.dir *.jou *.log *.pb
