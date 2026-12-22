# Compact USB HID host FPGA core

nand2mario

`usb_hid_host` is a compact, vendor-independent FPGA core supporting USB keyboards, mice, gamepads, Xbox 360/XInput, Switch Pro, USB hubs, and (optionally) USB-MIDI, all using **a few hundred LUTs**. It is designed for FPGA retro gaming and computing projects and uses an all-in-one design.

Two selectable engines are offered behind [rtl/usb_hid_host.v](rtl/usb_hid_host.v):

* **Default (`MINIMAL=0`, 48 MHz):** USB 2.0 Full-Speed (12 Mbps) & Low-Speed (1.5 Mbps), keyboard, mouse + wheel, generic HID gamepads (runtime HID Report Descriptor parser), Xbox 360 / XInput, Switch Pro, USB hubs (4 port max), and opt-in USB-MIDI — in **~589–868 LUTs** and **2–5 BRAMs** (powered by a bit-serial [SERV](third_party/serv/) cpu).
* **Minimal (`MINIMAL=1`, 12 MHz):** Lightweight UKP engine (from v1) for USB 1.1 Low-Speed keyboards, mice, and basic gamepads in **~300 LUTs** and **1 BRAM**.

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

Please refer to [doc/usb_hid_host.md](doc/usb_hid_host.md) for a design overview of the core (and [doc/usb_hid_host_ukp.md](doc/usb_hid_host_ukp.md) for the minimal UKP engine).

## Note for v1 users

The original v1 codebase is preserved on the `v1` branch. The updated `usb_hid_host` port interface uses split `usb_dp_i/o/oe`, per-class report strobes, `dev_idx[1:0]` for hubs, 12-bit mouse, and analog gamepads. Existing v1 projects can use [rtl/usb_hid_host_v1.v](rtl/usb_hid_host_v1.v) as a drop-in wrapper with the exact v1 port list:

* `.MINIMAL(1)` on **12 MHz**: 1:1 minimal engine.
* `.MINIMAL(0)` on **48 MHz**: default engine (USB 2.0 FS + HID report descriptor parser + Xbox 360/XInput) with no port changes.

## Resource Usage

| Mode | Xilinx 7-series | Gowin GW2A | Lattice ECP5 | Altera Cyc4E |
|---|---|---|---|---|
| **Default** | 589 LUT6, 2 RAMB36 | 797 LUT4, 5 BRAM | 868 LUT4, 5 BRAM | 1,140 LE, 9 M9K |
| **Minimal** | 416 LUT6, 0 BRAM | 333 LUT4, 1 BRAM | 325 LUT4, 1 BRAM | 814 LE, 0 BRAM |

## Sample projects & verification

* [Tang Console 60K](boards/tang-console-60k/) (Gowin GW5AT-60B, default engine, Gowin EDA): `make bitstream-console60k`
* [Tang Nano 20K](boards/tang-nano-20k/) (Gowin GW2AR-18C, default engine, Yosys + nextpnr-himbaechel): `make bitstream-nano20k`
* [IceSugar-Pro](boards/icesugar-pro/), [Machdyne Schoko](boards/schoko/), and [ULX3S](boards/ulx3s/) (Lattice ECP5, minimal engine, Yosys + nextpnr-ecp5): run `make` in each board directory.
* [iCEBreaker](boards/icebreaker/) and [Machdyne Riegel](boards/riegel/) (Lattice iCE40, minimal engine, Yosys + nextpnr-ice40): run `make` in each board directory.
* Simulation & 4-vendor synthesis audit: `make test-all && make test-configs && make synth-audit`

Connect your USB devices and expect results similar to the following.

<img src='doc/screenshot.png' width=450> <img src='doc/usb_hid_host.jpg' width=380>

## Credit

* Minimal UKP engine based on [hi631's Tang Nano 9K NES project](https://github.com/hi631/tang-nano-9K/tree/master/NES).
* Soft CPU powered by Olof Kindgren's [SERV](https://github.com/olofk/serv) (ISC License).
* XInput third-party init, Switch Pro (`057e:2009`), and disconnect-release behavior inspired by [m1nl/usb_hid_host](https://github.com/m1nl/usb_hid_host).
