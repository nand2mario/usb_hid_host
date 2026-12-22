TARGET=usb_hid_host_demo
TOP=usb_hid_host_demo

COM=../common
RTL=../../rtl

OBJS+=top.v clock.v $(COM)/hid_printer.v $(COM)/uart_tx_V2.v $(RTL)/usb_hid_host_min.v $(RTL)/usb_hid_host_v1.v $(RTL)/usb_hid_host_min_rom.hex

all: ${TARGET}.bin

$(TARGET).json: $(OBJS)
	yosys build.ys

$(TARGET).asc: $(TARGET).json
	nextpnr-ice40 --hx4k --package bg121 --json $< --asc $@ --pcf $(TARGET).pcf

$(TARGET).bin: $(TARGET).asc
	icepack $< $@

prog:
	ldprog -s $(TARGET).bin

clean:
	rm -f *.bin *.config *.asc *.json

.PHONY: prog clean
