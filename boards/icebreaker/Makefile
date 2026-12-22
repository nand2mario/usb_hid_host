TARGET=usb_hid_host_demo
TOP=usb_hid_host_demo

COM=../common
RTL=../../rtl

OBJS+=top.v $(COM)/hid_printer.v $(COM)/uart_tx_V2.v $(RTL)/usb_hid_host_min.v $(RTL)/usb_hid_host_v1.v $(RTL)/usb_hid_host_min_rom.hex

all: ${TARGET}.bin

$(TARGET).json: $(OBJS)
	yosys build.ys

$(TARGET).asc: $(TARGET).json
	nextpnr-ice40 --up5k --package sg48 --json $< --asc $@ --pcf $(TARGET).pcf --freq 24

$(TARGET).bin: $(TARGET).asc
	icepack $< $@

prog:
	iceprog $(TARGET).bin

clean:
	rm -f *.bin *.config *.asc *.json

.PHONY: prog clean
