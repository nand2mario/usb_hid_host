# Compact USB HID host FPGA core

nand2mario

`usb_hid_host` is a compact, vendor-independent FPGA core supporting USB keyboards, mice, gamepads, Xbox 360/XInput, Switch Pro, USB hubs, and (optionally) USB-MIDI. It is designed for FPGA retro gaming and computing projects and uses an all-in-one design with **zero vendor-specific primitives**.

v2 offers two selectable engines behind [rtl/usb_hid_host.v](rtl/usb_hid_host.v):

* **Default (`MINIMAL=0`, 48 MHz):** USB 2.0 Full-Speed (12 Mbps) & Low-Speed (1.5 Mbps), keyboard, mouse + wheel, generic HID gamepads (runtime HID Report Descriptor parser), Xbox 360 / XInput (with rumble), Switch Pro (`057e:2009`), 1-level 4-port USB hubs, and opt-in USB-MIDI — in **~589–868 LUTs** and **2–5 BRAMs** (powered by a bit-serial [SERV](third_party/serv/) core).
* **Minimal (`MINIMAL=1`, 12 MHz):** The original v1 UKP engine for USB 1.1 Low-Speed keyboards, mice, and basic gamepads in **~290–345 LUTs** and **1 BRAM** (no RISC-V toolchain needed).

## Usage

For the default build (Keyboard + Mouse + Gamepad + XInput + Switch Pro + Hub, MIDI off), add `rtl/*.v`, `third_party/serv/rtl/*.v`, and the prebuilt [rtl/usb_hid_host_fw.hex](rtl/usb_hid_host_fw.hex) to your project and instantiate `usb_hid_host`. See [rtl/usb_hid_host.v](rtl/usb_hid_host.v) for port documentation.

To customize features or size, rebuild the firmware with `make fw` (requires `riscv-gcc`; auto-sizes BRAM to 4 / 6 / 8 KB and generates `build/usb_hid_host_cfg.vh`):

```sh
make fw                                # Default: KBD+MOUSE+GAMEPAD+XINPUT+HUB (MIDI=0, OPT=lut, 8 KB)
make fw OPT=bram                       # RV32IC compressed (smallest BRAM)
make fw OPT=fast                       # QERV W=4 (~2x faster polling)
make fw CFG_MIDI=1                     # Enable USB-MIDI
make fw CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HID_RDESC=0   # Boot Kbd+Mouse+Hub only
```

Individual toggles (default `1` unless noted): `CFG_KBD`, `CFG_MOUSE`, `CFG_GAMEPAD`, `CFG_XINPUT`, `CFG_HUB`, `CFG_HID_RDESC`, `CFG_RUMBLE`, `CFG_MIDI=0`, `CFG_UART_DBG=0`.

For FPGA boards with PMOD ports, [usb_host_pmod](https://github.com/nand2mario/usb_host_pmod) is designed to work with `usb_hid_host`.

## Note for v1 users

v2 changes the `usb_hid_host` port interface (split `usb_dp_i/o/oe`, per-class report strobes, `dev_idx[1:0]` for hubs, 12-bit mouse, analog gamepad). Existing v1 projects can use [rtl/usb_hid_host_v1.v](rtl/usb_hid_host_v1.v) as a drop-in wrapper with the exact v1 port list:

* `.MINIMAL(1)` on **12 MHz**: 1:1 original v1 core.
* `.MINIMAL(0)` on **48 MHz**: upgrades to USB 2.0 FS + HID report descriptor parser + Xbox 360/XInput with no port changes.

## Resource Usage (`ENABLE_UART_DBG=0`)

| Mode | Xilinx 7-series | Gowin GW2A (Gowin EDA / Yosys) | Lattice ECP5 | Altera Cyc4E |
|---|---|---|---|---|
| **`MINIMAL=1`** (12 MHz) | 416 LUT6, 0 BRAM | 290 LUT4+43 ALU / 434 LUT4, 1 BRAM | 325 LUT4, 1 BRAM | 814 LE, 0 BRAM |
| **`MINIMAL=0`** (Default `OPT=lut`, 8 KB) | 589 LUT6, 2 RAMB36 | 782 LUT4+15 ALU / 798 LUT4, 5 BRAM | 868 LUT4, 5 BRAM | 1,140 LE, 9 M9K |

## Sample projects & verification

* [Tang Console 60K](boards/tang-console-60k/) (Gowin GW5AT-60B, v2 core, Gowin EDA): `make bitstream-console60k`
* [Tang Nano 20K](boards/tang-nano-20k/) (Gowin GW2AR-18C, v2 core, Yosys + nextpnr-himbaechel): `make bitstream-nano20k`
* [IceSugar-Pro](boards/icesugar-pro/), [Machdyne Schoko](boards/schoko/), and [ULX3S](boards/ulx3s/) (Lattice ECP5, `MINIMAL=1` v1 demo, Yosys + nextpnr-ecp5): run `make` in each board directory.
* [iCEBreaker](boards/icebreaker/) and [Machdyne Riegel](boards/riegel/) (Lattice iCE40, `MINIMAL=1` v1 demo, Yosys + nextpnr-ice40): run `make` in each board directory.
* Simulation & 4-vendor synthesis audit: `make test-all && make test-configs && make synth-audit`

Connect your USB devices and expect results similar to the following.

<img src='doc/screenshot.png' width=450> <img src='doc/usb_hid_host.jpg' width=380>

## Credit

* Original v1 UKP core based on [hi631's Tang Nano 9K NES project](https://github.com/hi631/tang-nano-9K/tree/master/NES).
* Soft CPU powered by Olof Kindgren's [SERV](https://github.com/olofk/serv) (ISC License).
* XInput third-party init, Switch Pro (`057e:2009`), and disconnect-release behavior inspired by [m1nl/usb_hid_host](https://github.com/m1nl/usb_hid_host).
