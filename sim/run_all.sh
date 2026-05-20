#!/bin/bash
set -e

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

mkdir -p sim/build

echo "[1/3] Running tb_ce_gen..."
iverilog -g2012 -I rtl \
    -o sim/build/tb_ce_gen.out \
    rtl/ce_gen.v \
    tb/tb_ce_gen.v
vvp sim/build/tb_ce_gen.out

echo "[2/3] Running tb_interp_main_repeat..."
iverilog -g2012 -I rtl \
    -o sim/build/tb_interp_main_repeat.out \
    rtl/ce_gen.v \
    rtl/polyphase_fir_core.v \
    rtl/interp2_stage.v \
    rtl/interp_main.v \
    tb/tb_interp_main_repeat.v
vvp sim/build/tb_interp_main_repeat.out

echo "[3/3] Running tb_interp_main_modes..."
iverilog -g2012 -I rtl \
    -o sim/build/tb_interp_main_modes.out \
    rtl/ce_gen.v \
    rtl/polyphase_fir_core.v \
    rtl/interp2_stage.v \
    rtl/interp_main.v \
    tb/tb_interp_main_modes.v
vvp sim/build/tb_interp_main_modes.out

echo "All simulations finished."
echo "VCD:"
echo "  sim/interp_main_repeat.vcd"
echo "  sim/interp_main_modes.vcd"
