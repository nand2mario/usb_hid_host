# Makefile for usb_hid_host v2 (Ultra-Compact Portable USB 2.0 FS/LS + Minimal UKP Host)
#
# Quick examples:
#   make fw                                         # Default: KBD+MOUSE+GAMEPAD+XINPUT+HUB (MIDI=0, OPT=lut, BRAM_KB=auto)
#   make fw OPT=bram                                # RV32IC compressed (fits default config in 6 KB = 3 BSRAM!)
#   make fw OPT=fast                                # QERV W=4 datapath (~3.5x faster polling)
#   make fw CFG_MIDI=1                              # Add USB-MIDI support
#   make fw CFG_KBD=0 CFG_MOUSE=0 CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HUB=0 CFG_MIDI=1  # MIDI-only (auto-sizes to 4 KB!)
#   make fw CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HID_RDESC=0                              # KBD+MOUSE+HUB boot-only (4 KB!)
#   make update-prebuilt                            # Refresh checked-in rtl/usb_hid_host_fw.hex for default config

RISCV_PREFIX  ?= riscv64-unknown-elf-
RISCV_TOOLBIN ?=

CC      := $(RISCV_PREFIX)gcc
OBJCOPY := $(RISCV_PREFIX)objcopy
OBJDUMP := $(RISCV_PREFIX)objdump
SIZE    := $(RISCV_PREFIX)size

YOSYS      ?= yosys
NEXTPNR    ?= nextpnr-himbaechel
GOWIN_PACK ?= gowin_pack
GW_SH      ?= gw_sh

IVERILOG ?= iverilog
VVP      ?= vvp

BUILD := build

# =========================================================================
# Fine-Grained Feature & Optimization Controls
# =========================================================================
# Device classes (MIDI & UART debug default OFF; others default ON)
CFG_KBD       ?= 1
CFG_MOUSE     ?= 1
CFG_GAMEPAD   ?= 1
CFG_XINPUT    ?= 1
CFG_HUB       ?= 1
CFG_MIDI      ?= 0

# Fine-grained sub-features
CFG_HID_RDESC ?= $(shell if [ "$(CFG_GAMEPAD)" = "1" ] || [ "$(CFG_MOUSE)" = "1" ]; then echo 1; else echo 0; fi)
CFG_RUMBLE    ?= $(CFG_XINPUT)
CFG_UART_DBG  ?= 0

# Optimization goal: lut (RV32I W=1, smallest LUT), bram (RV32IC W=1, fewest BRAM), fast (RV32I W=4 QERV)
OPT ?= lut

ifeq ($(OPT),bram)
  CPU_W      ?= 1
  COMPRESSED ?= 1
else ifeq ($(OPT),fast)
  CPU_W      ?= 4
  COMPRESSED ?= 0
else
  CPU_W      ?= 1
  COMPRESSED ?= 0
endif

# BRAM size in KB: auto (smallest of 4/6/8 KB that fits + 512B stack) or explicit 4 / 6 / 8
BRAM_KB ?= auto

ifeq ($(COMPRESSED),1)
  MARCH := rv32ic
else
  MARCH := rv32i
endif
MABI := ilp32

CFG_FLAGS := -DCFG_KBD=$(CFG_KBD) -DCFG_MOUSE=$(CFG_MOUSE) \
             -DCFG_GAMEPAD=$(CFG_GAMEPAD) -DCFG_XINPUT=$(CFG_XINPUT) \
             -DCFG_HUB=$(CFG_HUB) -DCFG_MIDI=$(CFG_MIDI) \
             -DCFG_HID_RDESC=$(CFG_HID_RDESC) -DCFG_RUMBLE=$(CFG_RUMBLE) \
             -DCFG_UART_DBG=$(CFG_UART_DBG)

B_FLAG := $(if $(RISCV_TOOLBIN),-B$(RISCV_TOOLBIN),)

CFLAGS := $(B_FLAG) -march=$(MARCH) -mabi=$(MABI) \
          -Os -flto -msave-restore -ffreestanding -fno-builtin -fno-pic -fno-pie \
          -fno-stack-protector -ffunction-sections -fdata-sections \
          -Wall -Wextra -Wno-unused-parameter \
          -Ifw/common -Ifw/usb $(CFG_FLAGS) $(EXTRA_CFLAGS)

LDFLAGS := $(B_FLAG) -march=$(MARCH) -mabi=$(MABI) \
           -nostdlib -static -no-pie

FW_SRCS := \
	fw/common/crt0.S \
	fw/usb/usb_core.c \
	fw/usb/usb_hid.c \
	fw/usb/usb_xinput.c \
	fw/usb/usb_midi.c \
	fw/usb/usb_hub.c \
	fw/main.c

SERV_DIR := third_party/serv/rtl
SERV_SRCS := \
	$(SERV_DIR)/serv_aligner.v \
	$(SERV_DIR)/serv_alu.v \
	$(SERV_DIR)/serv_bufreg.v \
	$(SERV_DIR)/serv_bufreg2.v \
	$(SERV_DIR)/serv_compdec.v \
	$(SERV_DIR)/serv_csr.v \
	$(SERV_DIR)/serv_ctrl.v \
	$(SERV_DIR)/serv_debug.v \
	$(SERV_DIR)/serv_decode.v \
	$(SERV_DIR)/serv_immdec.v \
	$(SERV_DIR)/serv_mem_if.v \
	$(SERV_DIR)/serv_rf_if.v \
	$(SERV_DIR)/serv_rf_ram.v \
	$(SERV_DIR)/serv_rf_ram_if.v \
	$(SERV_DIR)/serv_state.v \
	$(SERV_DIR)/serv_top.v \
	$(SERV_DIR)/serv_rf_top.v

CORE_SRCS := \
	$(SERV_SRCS) \
	rtl/serv_8bit_bram.v \
	rtl/usb_sie_phy.v \
	rtl/host_out_regs.v \
	rtl/uart_tx_mini.v \
	rtl/usb_hid_host_min.v \
	rtl/usb_hid_host.v

.PHONY: all fw fw-sim update-prebuilt sim-phy-sie sim-soc sim-hub-slow sim-minimal test-all test-configs \
        synth-audit bitstream-console60k flash-console60k bitstream-nano20k flash-nano20k \
        clean-fw clean

all: fw

$(BUILD):
	mkdir -p $(BUILD)

fw: | $(BUILD)
	python3 tools/build_fw.py \
	  --cc "$(CC)" --size "$(SIZE)" --objcopy "$(OBJCOPY)" --objdump "$(OBJDUMP)" \
	  --cflags "$(CFLAGS)" --ldflags "$(LDFLAGS)" --srcs "$(FW_SRCS)" \
	  --out-prefix "$(BUILD)/fw" --bram-kb "$(BRAM_KB)" \
	  --cfg-vh "$(BUILD)/usb_hid_host_cfg.vh" \
	  --cpu-w "$(CPU_W)" --compressed "$(COMPRESSED)" \
	  --cfg-kbd "$(CFG_KBD)" --cfg-mouse "$(CFG_MOUSE)" \
	  --cfg-gamepad "$(CFG_GAMEPAD)" --cfg-xinput "$(CFG_XINPUT)" \
	  --cfg-rumble "$(CFG_RUMBLE)" --cfg-midi "$(CFG_MIDI)" \
	  --cfg-hub "$(CFG_HUB)" --cfg-uart-dbg "$(CFG_UART_DBG)"

update-prebuilt:
	$(MAKE) fw OPT=lut BRAM_KB=8 CFG_KBD=1 CFG_MOUSE=1 CFG_GAMEPAD=1 CFG_XINPUT=1 CFG_HUB=1 CFG_MIDI=0 CFG_UART_DBG=0
	cp -f $(BUILD)/fw.hex rtl/usb_hid_host_fw.hex

fw-sim: | $(BUILD)
	python3 tools/build_fw.py \
	  --cc "$(CC)" --size "$(SIZE)" --objcopy "$(OBJCOPY)" --objdump "$(OBJDUMP)" \
	  --cflags "$(CFLAGS) -DSIM_FAST" --ldflags "$(LDFLAGS)" --srcs "$(FW_SRCS)" \
	  --out-prefix "$(BUILD)/fw_sim" --bram-kb "$(BRAM_KB)" \
	  --cfg-vh "$(BUILD)/fw_sim_cfg.vh" \
	  --cpu-w "$(CPU_W)" --compressed "$(COMPRESSED)" \
	  --cfg-kbd "$(CFG_KBD)" --cfg-mouse "$(CFG_MOUSE)" \
	  --cfg-gamepad "$(CFG_GAMEPAD)" --cfg-xinput "$(CFG_XINPUT)" \
	  --cfg-rumble "$(CFG_RUMBLE)" --cfg-midi "$(CFG_MIDI)" \
	  --cfg-hub "$(CFG_HUB)" --cfg-uart-dbg "$(CFG_UART_DBG)"

sim-phy-sie: | $(BUILD)
	$(IVERILOG) -g2012 -o $(BUILD)/tb_phy_sie.vvp rtl/serv_8bit_bram.v rtl/usb_sie_phy.v sim/usb_phy_gpio.v sim/tb_phy_sie.v
	$(VVP) $(BUILD)/tb_phy_sie.vvp

sim-minimal: | $(BUILD)
	$(IVERILOG) -g2012 -DSIM_FAST -o $(BUILD)/tb_minimal.vvp $(CORE_SRCS) rtl/usb_hid_host_v1.v sim/usb_phy_gpio.v sim/tb_minimal.v
	$(VVP) $(BUILD)/tb_minimal.vvp

DEV_MODE ?= 0

sim-soc: fw-sim
	$(IVERILOG) -g2012 -DINIT_BRAM_HEX -DSERV_CLEAR_RAM \
	  -I$(BUILD) \
	  -P tb_usb_hid_host.DEV_MODE=$(DEV_MODE) \
	  -o $(BUILD)/tb_host.vvp $(CORE_SRCS) sim/usb_phy_gpio.v sim/tb_usb_hid_host.v
	$(VVP) $(BUILD)/tb_host.vvp

# A hub with a device that is not ready in time: the mouse next to it must still work
sim-hub-slow: fw-sim
	$(IVERILOG) -g2012 -DINIT_BRAM_HEX -DSERV_CLEAR_RAM -I$(BUILD) \
	  -o $(BUILD)/tb_hub_slow.vvp $(CORE_SRCS) sim/usb_phy_gpio.v sim/tb_hub_slow_device.v
	$(VVP) $(BUILD)/tb_hub_slow.vvp

test-all: sim-phy-sie sim-minimal
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=0
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=1
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=2
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=3
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=4
	$(MAKE) sim-soc CFG_MIDI=1 DEV_MODE=5
	$(MAKE) sim-hub-slow

test-configs:
	# Default config (CFG_MIDI=0, OPT=lut) -> 8 KB
	$(MAKE) sim-soc DEV_MODE=4
	# Default config w/ OPT=bram -> auto-sizes to 6 KB (3 BSRAM!)
	$(MAKE) sim-soc OPT=bram DEV_MODE=4
	# MIDI-only -> auto-sizes to 4 KB (2 BSRAM) on pure RV32I!
	$(MAKE) sim-soc CFG_KBD=0 CFG_MOUSE=0 CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HUB=0 CFG_MIDI=1 DEV_MODE=3
	# Boot KBD+MOUSE+HUB (CFG_HID_RDESC=0) -> auto-sizes to 4 KB on pure RV32I!
	$(MAKE) sim-soc CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HID_RDESC=0 CFG_MIDI=0 DEV_MODE=0
	# Fast QERV (OPT=fast, W=4)
	$(MAKE) sim-soc OPT=fast DEV_MODE=2

synth-audit:
	./tools/synth_audit.sh

# =========================================================================
# Tang Console 60K (GW5AT-60B) via Gowin EDA (gw_sh)
# =========================================================================
CONSOLE60K_SRCS := \
	boards/tang-console-60k/defines.v \
	boards/tang-console-60k/gowin_pll_usb.v \
	boards/tang-console-60k/top.v

$(BUILD)/tang_console_60k.fs: $(BUILD)/fw.hex $(CORE_SRCS) $(CONSOLE60K_SRCS) boards/tang-console-60k/console60k.cst boards/tang-console-60k/console60k.sdc boards/tang-console-60k/build_gowin.tcl
	QT_QPA_PLATFORM=offscreen $(GW_SH) boards/tang-console-60k/build_gowin.tcl
	cp -f impl/pnr/tang_console_60k.fs $@

bitstream-console60k:
	$(MAKE) fw OPT=bram BRAM_KB=8 CFG_MIDI=1 CFG_UART_DBG=1
	$(MAKE) $(BUILD)/tang_console_60k.fs

flash-console60k: $(BUILD)/tang_console_60k.fs
	openFPGALoader -b tangconsole $(BUILD)/tang_console_60k.fs

# =========================================================================
# Tang Nano 20K (GW2AR-18C) via Open-Source Yosys + nextpnr-himbaechel + gowin_pack
# =========================================================================
NANO20K_SRCS := \
	boards/tang-nano-20k/gowin_pll_48m.v \
	boards/tang-nano-20k/top.v

$(BUILD)/tang_nano_20k.json: $(BUILD)/fw.hex $(CORE_SRCS) $(NANO20K_SRCS) | $(BUILD)
	$(YOSYS) -q -p "read_verilog -DINIT_BRAM_HEX $(CORE_SRCS) $(NANO20K_SRCS); synth_gowin -family gw2a -nolutram -nowidelut -noalu -top usb_hid_host_nano20k -json $@"

$(BUILD)/tang_nano_20k_pnr.json: $(BUILD)/tang_nano_20k.json boards/tang-nano-20k/nano2k.cst
	$(NEXTPNR) --json $< --write $@ --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=boards/tang-nano-20k/nano2k.cst --freq 48

$(BUILD)/tang_nano_20k.fs: $(BUILD)/tang_nano_20k_pnr.json
	$(GOWIN_PACK) -d GW2A-18C -o $@ $<

bitstream-nano20k:
	$(MAKE) fw OPT=bram BRAM_KB=8 CFG_MIDI=1 CFG_UART_DBG=1
	$(MAKE) $(BUILD)/tang_nano_20k.fs

flash-nano20k: $(BUILD)/tang_nano_20k.fs
	openFPGALoader -b tangnano20k $(BUILD)/tang_nano_20k.fs

clean-fw:
	rm -f $(BUILD)/fw.elf $(BUILD)/fw.bin $(BUILD)/fw.hex $(BUILD)/usb_hid_host_cfg.vh

clean:
	rm -rf $(BUILD) impl
