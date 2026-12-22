# usb_hid_host — a Versatile Compact USB HID Host Core

nand2mario 12/2026

`usb_hid_host` is an all-in-one, vendor-independent USB 2.0 Full-Speed (12 Mbps) and Low-Speed (1.5 Mbps) host core for small FPGAs. It connects directly to the USB `D+`/`D-` pins through 3.3 V GPIO (no external PHY IC required) and decodes keyboards, mice, generic HID gamepads, Xbox 360/XInput controllers, Nintendo Switch Pro controllers, 4-port USB hubs, and (optionally) USB-MIDI in **~589–868 LUTs** and **2–5 BRAMs**.

For ultra-tight designs that only need USB 1.1 Low-Speed HID, setting `MINIMAL=1` selects the original 12 MHz UKP microcode engine (~300 LUTs, 1 BRAM). See [usb_hid_host_ukp.md](usb_hid_host_ukp.md) for the UKP architecture.

## Why a Bit-Serial CPU + Soft USB PHY?

Real-world USB Full-Speed devices require dynamic descriptor parsing, multi-interface enumeration, HID Report Descriptor parsing, hub port management, and device-specific initialization (such as Xbox 360 LED/rumble or Switch Pro wake commands). Implementing all of that in fixed RTL or hand-written microcode quickly outgrows a small FPGA.

Instead, `usb_hid_host` pairs a bit-serial RISC-V CPU with a soft USB PHY/SIE in a single 48 MHz clock domain:

```text
                       usbclk (48 MHz)
                              │
  ┌───────────────────────────┴────────────────────────────┐
  │                     usb_hid_host                       │
  │                                                        │
  │  ┌──────────────┐   32b↔8b    ┌────────────────────┐   │
  │  │  SERV (W=1)  │◄───────────►│  BRAM (4 / 6 / 8KB)│   │
  │  │  RV32I CPU   │  1-port RAM │                    │   │
  │  └──────┬───────┘             └─────────▲──────────┘   │
  │         │ MMIO (2-bit decode)           │ zero-copy    │
  │         ├──────────────────────┐        │ byte DMA     │
  │         ▼                      ▼        ▼              │
  │  ┌──────────────┐       ┌──────────────────────────┐   │
  │  │ host_out_regs│       │       usb_sie_phy        │◄──┼──► usb_dp / usb_dm
  │  │ (kbd/mse/pad │       │(NRZI, bit-stuff, CRC16,  │   │    (3.3V GPIO)
  │  │  /midi/stat) │       │ SOF/timer, PRE, auto-ACK)│   │
  │  └──────────────┘       └──────────────────────────┘   │
  └────────────────────────────────────────────────────────┘
```

1. **SERV bit-serial RISC-V CPU (`third_party/serv/`):** Processes 1 bit per clock (~150–200 LUTs), running a clean, modular C USB host stack (`fw/usb/`) with plenty of headroom for 1 ms USB frame polling. Optional `OPT=bram` enables RV32IC compressed instructions, and `OPT=fast` switches to 4-bit QERV (`CPU_W=4`).
2. **Unified 8-bit BRAM (`rtl/serv_8bit_bram.v`):** Holds firmware code, stack, and the 68-byte USB packet buffer in a single byte-wide BRAM (4, 6, or 8 KB). SERV's bit-serial bus naturally hides byte-serialization overhead, saving BRAM blocks and eliminating separate TX/RX FIFOs.
3. **Fused half-duplex SIE + GPIO PHY (`rtl/usb_sie_phy.v`):** Handles the physical interface as well as USB packet and transaction control (called a Serial Interface Engine, or SIE, in USB parlance). Because USB is half-duplex, TX and RX share one shift register, bit timer, and CRC16 unit. Hardware streams bytes via DMA, handles NRZI, bit-stuffing, CRC16, Hub `PRE` preambles, 1 ms SOF/keep-alive generation, and automatic `ACK`.
4. **Thin output registers (`rtl/host_out_regs.v`):** Firmware writes decoded HID/XInput/MIDI state to memory-mapped registers at `0x2000_0000`, driving clean parallel Verilog ports and single-cycle report strobes for your FPGA logic.

## Hardware Connection

Connect a USB-A receptacle to two 3.3 V FPGA GPIO pins (with 15 kΩ pull-down resistors on `D+` and `D-` to `GND` for host-side termination, plus 22–33 Ω series resistors if your board does not include them):

* `VBUS` → 5 V
* `GND` → GND
* `D+` → FPGA `usb_dp` (with 15 kΩ pull-down to GND)
* `D-` → FPGA `usb_dm` (with 15 kΩ pull-down to GND)

For boards with PMOD headers, [usb_host_pmod](https://github.com/nand2mario/usb_host_pmod) provides the USB-A socket and termination resistors directly.

## Firmware & Build-Time Customization

The firmware (`fw/`) is modular C compiled with `riscv-gcc -Os -flto`:

* `fw/usb/usb_core.c`: Enumeration (with 2nd root reset, empty-probe tolerance, and timeout retries), control transfers, zero-copy interrupt polling, and disconnect zero-out pulses.
* `fw/usb/usb_hid.c`: Boot keyboard (6KRO), boot/report-descriptor mouse (+ wheel), runtime HID Report Descriptor parser for generic gamepads, and Switch Pro (`057e:2009`) wake + `0x30` report decoding.
* `fw/usb/usb_xinput.c`: Wired Xbox 360 / XInput (`FF/5D/01` and `FF/5D/81` clones), LED init, optional `xpad` init read, 20-byte report decoding, and rumble OUT.
* `fw/usb/usb_hub.c`: 1-level 4-port USB Hub enumeration, port hot-plug polling, and Low-Speed-over-Full-Speed `PRE` transactions.
* `fw/usb/usb_midi.c`: Opt-in USB-MIDI (`01/03`) 32-bit event packet streaming.

You do not need a RISC-V toolchain to use the default build — a prebuilt image is checked in at [rtl/usb_hid_host_fw.hex](../rtl/usb_hid_host_fw.hex). To trim unused classes or switch optimization targets, run `make fw` with any combination of `CFG_*` flags and `OPT=lut|bram|fast`; `tools/build_fw.py` automatically selects the smallest BRAM size (4, 6, or 8 KB) and writes `build/usb_hid_host_cfg.vh`.

## Using the Core Outputs

Every decoded report pulses a 1-clock strobe (`kbd_report`, `mouse_report`, `pad_report`, or `midi_valid`) alongside `dev_idx[1:0]` (slot index `0..3` when using a hub) and `dev_type[2:0]`. On unplug (root or hub port), the core emits a zeroed report strobe so keys and buttons never stick.

* **Keyboard:** `kbd_modifiers` (modifier bitmask) and `kbd_key1..kbd_key6` (USB HID usage scancodes, up to 6-key rollover).
* **Mouse:** `mouse_btn[7:0]`, signed 12-bit `mouse_dx` / `mouse_dy`, and signed 8-bit `mouse_wheel`.
* **Gamepad / XInput / Switch Pro:** Unified `pad_dpad[3:0]` (`{up, down, left, right}`), `pad_btns[11:0]` (`{r3, l3, guide, start, select, rb, lb, y, x, b, a, extra}`), signed 8-bit sticks `pad_lx/ly/rx/ry`, triggers `pad_lt/rt`, and optional XInput rumble input `pad_rumble[15:0]`.
* **USB-MIDI (`ENABLE_MIDI=1`):** Raw 32-bit USB-MIDI Event Packet on `midi_pkt` with `midi_valid` strobe.

For legacy v1 port compatibility (`inout usb_dp/usb_dm`, `typ`, `report`, `game_l..sta`), instantiate [rtl/usb_hid_host_v1.v](../rtl/usb_hid_host_v1.v) with `.MINIMAL(1)` (12 MHz UKP) or `.MINIMAL(0)` (48 MHz default engine).

## References

* [Minimal UKP engine design doc](usb_hid_host_ukp.md)
* [SERV — Award-winning bit-serial RISC-V CPU](https://github.com/olofk/serv)
* [USB in a Nutshell](https://www.beyondlogic.org/usbnutshell/usb1.shtml)
* [OSDev Wiki: USB Human Interface Devices](https://wiki.osdev.org/USB_Human_Interface_Devices)
* [Understanding HID report descriptors](http://who-t.blogspot.com/2018/12/understanding-hid-report-descriptors.html)
