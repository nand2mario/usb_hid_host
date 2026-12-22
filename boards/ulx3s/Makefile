TARGET=usb_hid_host_demo

COM=../common
RTL=../../rtl

OBJS+=top.v clock.v $(COM)/hid_printer.v $(COM)/uart_tx_V2.v $(RTL)/usb_hid_host_min.v $(RTL)/usb_hid_host_v1.v $(RTL)/usb_hid_host_min_rom.hex

all: ${TARGET}.bit

$(TARGET).json: $(OBJS)
	yosys build.ys

$(TARGET)_out.config: $(TARGET).json
	nextpnr-ecp5 --85k --package CABGA381 --speed 6 --json $< --textcfg $@ --lpf ulx3s_v20.lpf --freq 65

$(TARGET).bit: $(TARGET)_out.config
	ecppack --compress --freq 62.0 --input $< --bit $@
	ecppack $< --compress --freq 62.0 --svf-rowsize 800000 --svf ${TARGET}.svf

${TARGET}.svf: ${TARGET}.bit

prog: ${TARGET}.svf
	icesprog $(TARGET).bit

clean:
	rm -f *.svf *.bit *.config *.json

.PHONY: prog clean

