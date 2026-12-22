TARGET=usb_hid_host_demo
TOP=usb_hid_host_demo

COM=../common
RTL=../../rtl

OBJS+=top.v clock.v $(COM)/hid_printer.v $(COM)/uart_tx_V2.v $(RTL)/usb_hid_host_min.v $(RTL)/usb_hid_host_v1.v $(RTL)/usb_hid_host_min_rom.hex

all: ${TARGET}.bit

$(TARGET).json: $(OBJS)
	yosys build.ys

$(TARGET)_out.config: $(TARGET).json
	nextpnr-ecp5 --45k --package CABGA256 --speed 8 --json $< --textcfg $@ --lpf $(TARGET).lpf --freq 65

$(TARGET).bit: $(TARGET)_out.config
	ecppack --svf ${TARGET}.svf $< $@

${TARGET}.svf: ${TARGET}.bit

prog: ${TARGET}.svf
	openFPGALoader -c dirtyJtag $(TARGET).bit

clean:
	rm -f *.svf *.bit *.config *.json

.PHONY: prog clean
