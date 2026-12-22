#!/usr/bin/env bash
# synth_audit.sh : Multi-vendor synthesis audit for usb_hid_host v2 (0 vendor primitives in rtl/)
# Vendors: Gowin GW2A, Lattice ECP5, Xilinx 7-series (Artix-7), Altera/Intel Cyclone IV E
set -euo pipefail

YOSYS="${YOSYS:-yosys}"
SERV_DIR="third_party/serv/rtl"
SRCS="$SERV_DIR/serv_aligner.v $SERV_DIR/serv_alu.v $SERV_DIR/serv_bufreg.v $SERV_DIR/serv_bufreg2.v $SERV_DIR/serv_compdec.v $SERV_DIR/serv_csr.v $SERV_DIR/serv_ctrl.v $SERV_DIR/serv_debug.v $SERV_DIR/serv_decode.v $SERV_DIR/serv_immdec.v $SERV_DIR/serv_mem_if.v $SERV_DIR/serv_rf_if.v $SERV_DIR/serv_rf_ram.v $SERV_DIR/serv_rf_ram_if.v $SERV_DIR/serv_state.v $SERV_DIR/serv_top.v $SERV_DIR/serv_rf_top.v rtl/serv_8bit_bram.v rtl/usb_sie_phy.v rtl/host_out_regs.v rtl/uart_tx_mini.v rtl/usb_hid_host_min.v rtl/usb_hid_host.v"

run_case() {
    local name="$1"
    local vendor="$2"
    local synth_cmd="$3"
    local chparam_args="$4"

    local out stat_blk
    out=$($YOSYS -p "read_verilog $SRCS; chparam $chparam_args usb_hid_host; $synth_cmd -top usb_hid_host; stat" 2>&1)
    stat_blk=$(echo "$out" | awk '/Printing statistics\./ {p=1; buf=""} p {buf=buf $0 "\n"} END {printf "%s", buf}')

    local luts=0 ffs=0 brams=0 alus=0 rams=0
    case "$vendor" in
        gowin)
            luts=$(echo "$stat_blk"  | awk '$2 ~ /^LUT[1-4]$/ {s+=$1} END {print s+0}')
            alus=$(echo "$stat_blk"  | awk '$2 == "ALU" {s+=$1} END {print s+0}')
            ffs=$(echo "$stat_blk"   | awk '$2 ~ /^DFF/ {s+=$1} END {print s+0}')
            brams=$(echo "$stat_blk" | awk '$2 ~ /^(SP|SDP|DP|pROM)/ {s+=$1} END {print s+0}')
            printf "%-30s | %-12s | %4d LUT4 (+%3d ALU) | %4d FF | %2d BSRAM\n" "$name" "Gowin GW2A" "$luts" "$alus" "$ffs" "$brams"
            ;;
        ecp5)
            luts=$(echo "$stat_blk"  | awk '$2 == "LUT4" {s+=$1} END {print s+0}')
            ffs=$(echo "$stat_blk"   | awk '$2 == "TRELLIS_FF" {s+=$1} END {print s+0}')
            brams=$(echo "$stat_blk" | awk '$2 == "DP16KD" {s+=$1} END {print s+0}')
            printf "%-30s | %-12s | %4d LUT4           | %4d FF | %2d DP16KD\n" "$name" "Lattice ECP5" "$luts" "$ffs" "$brams"
            ;;
        xilinx)
            luts=$(echo "$stat_blk"  | awk '$2 ~ /^LUT[1-6]$/ {s+=$1} END {print s+0}')
            ffs=$(echo "$stat_blk"   | awk '$2 ~ /^FD/ {s+=$1} END {print s+0}')
            brams=$(echo "$stat_blk" | awk '$2 ~ /^RAMB(18|36)E1$/ {s+=$1} END {print s+0}')
            rams=$(echo "$stat_blk"  | awk '$2 == "RAM64M" {s+=$1} END {print s+0}')
            printf "%-30s | %-12s | %4d LUT6 (+%2d R64) | %4d FF | %2d RAMB36\n" "$name" "Xilinx 7-ser" "$luts" "$rams" "$ffs" "$brams"
            ;;
        intel)
            luts=$(echo "$stat_blk"  | awk '$2 == "cycloneive_lcell_comb" {s+=$1} END {print s+0}')
            ffs=$(echo "$stat_blk"   | awk '$2 == "dffeas" {s+=$1} END {print s+0}')
            brams=$(echo "$stat_blk" | awk '$2 == "altsyncram" {s+=$1} END {print s+0}')
            printf "%-30s | %-12s | %4d LE (LUT4)      | %4d FF | %2d M9K\n" "$name" "Altera Cyc4E" "$luts" "$ffs" "$brams"
            ;;
    esac
}

echo "=== usb_hid_host v2 Multi-Vendor & Configuration Synthesis Audit ==="
echo "Config                         | Vendor       | Logic               | Regs    | Block RAM"
echo "-------------------------------+--------------+---------------------+---------+------------"

# 1. Mode & OPT comparison on Lattice ECP5
run_case "MINIMAL=1 (UKP, 12 MHz)"       ecp5 "synth_ecp5" "-set MINIMAL 1"
run_case "OPT=lut  (default, 8KB)"       ecp5 "synth_ecp5" "-set MINIMAL 0 -set BRAM_KB 8 -set CPU_W 1 -set COMPRESSED 0 -set ENABLE_MIDI 0 -set ENABLE_UART_DBG 0"
run_case "OPT=bram (default, 6KB)"       ecp5 "synth_ecp5" "-set MINIMAL 0 -set BRAM_KB 6 -set CPU_W 1 -set COMPRESSED 1 -set ENABLE_MIDI 0 -set ENABLE_UART_DBG 0"
run_case "OPT=fast (default, W=4, 8KB)"  ecp5 "synth_ecp5" "-set MINIMAL 0 -set BRAM_KB 8 -set CPU_W 4 -set COMPRESSED 0 -set ENABLE_MIDI 0 -set ENABLE_UART_DBG 0"
run_case "All + MIDI (8KB, OPT=lut)"     ecp5 "synth_ecp5" "-set MINIMAL 0 -set BRAM_KB 8 -set CPU_W 1 -set COMPRESSED 0 -set ENABLE_MIDI 1 -set ENABLE_UART_DBG 0"

echo "-------------------------------+--------------+---------------------+---------+------------"
# 2. All 4 FPGA vendors on Default config (MINIMAL=0, OPT=lut, 8KB, MIDI=0)
DEF_LUT="-set MINIMAL 0 -set BRAM_KB 8 -set CPU_W 1 -set COMPRESSED 0 -set ENABLE_KBD 1 -set ENABLE_MOUSE 1 -set ENABLE_GAMEPAD 1 -set ENABLE_RUMBLE 1 -set ENABLE_MIDI 0 -set ENABLE_HUB_PRE 1 -set ENABLE_UART_DBG 0"
run_case "Default (8KB, OPT=lut)"        gowin  "synth_gowin -family gw2a -nolutram -nowidelut -noalu" "$DEF_LUT"
run_case "Default (8KB, OPT=lut)"        ecp5   "synth_ecp5"                                           "$DEF_LUT"
run_case "Default (8KB, OPT=lut)"        xilinx "synth_xilinx -family xc7 -flatten"                    "$DEF_LUT"
run_case "Default (8KB, OPT=lut)"        intel  "synth_intel -family cycloneive"                       "$DEF_LUT"

echo "-------------------------------+--------------+---------------------+---------+------------"
# 3. All 4 FPGA vendors on MINIMAL=1 (UKP, 12 MHz)
run_case "MINIMAL=1 (UKP, 12 MHz)"       gowin  "synth_gowin -family gw2a -nolutram -nowidelut -noalu" "-set MINIMAL 1"
run_case "MINIMAL=1 (UKP, 12 MHz)"       ecp5   "synth_ecp5"                                           "-set MINIMAL 1"
run_case "MINIMAL=1 (UKP, 12 MHz)"       xilinx "synth_xilinx -family xc7 -flatten"                    "-set MINIMAL 1"
run_case "MINIMAL=1 (UKP, 12 MHz)"       intel  "synth_intel -family cycloneive -nobram"               "-set MINIMAL 1"
