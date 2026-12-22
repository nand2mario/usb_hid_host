// usb_hid_host.v : Ultra-Compact Portable USB 2.0 FS/LS Host Core (v2)
//
// Two selectable engines behind one unified module interface:
//   - MINIMAL=0 (default, usbclk = 48.000 MHz): SERV + fused usb_sie_phy
//       * USB 2.0 Full-Speed (12 Mbps) & Low-Speed (1.5 Mbps) + Hub PRE preamble
//       * HID Keyboard (6KRO), 12-bit Mouse + wheel, Generic HID Gamepad (Report Desc parser)
//       * Xbox 360 / XInput (LED init + 20B report + optional rumble OUT)
//       * Optional USB-MIDI (Audio/MIDI 01/03) & 1-level 4-port USB Hub
//       * 100% vendor-independent Verilog (Gowin, Xilinx, Altera/Intel, Lattice)
//   - MINIMAL=1 (usbclk = 12.000 MHz): Original UKP 4-bit engine (~350 LUT4 + 1 tiny ROM)
//       * USB 1.1 Low-Speed (1.5 Mbps) Boot Keyboard, Mouse, and basic Gamepad
//       * No RISC-V firmware build needed
//
// For drop-in v1 port compatibility (inout usb_dp/usb_dm, typ, report, game_l..sta),
// use usb_hid_host_v1.v.

`default_nettype none

module usb_hid_host #(
    parameter [0:0]   MINIMAL         = 1'b0,          // 0 = SERV+SIE (48 MHz), 1 = UKP (12 MHz)
    parameter integer BRAM_KB         = 8,             // 4 (2 BSRAM), 6 (3 BSRAM), or 8 (4 BSRAM)
    parameter integer CPU_W           = 1,             // 1 = SERV (OPT=lut/bram), 4 = QERV (OPT=fast)
    parameter [0:0]   COMPRESSED      = 1'b0,          // 0 = RV32I (OPT=lut), 1 = RV32IC (OPT=bram)
    parameter [0:0]   ENABLE_KBD      = 1'b1,
    parameter [0:0]   ENABLE_MOUSE    = 1'b1,
    parameter [0:0]   ENABLE_GAMEPAD  = 1'b1,
    parameter [0:0]   ENABLE_RUMBLE   = 1'b1,
    parameter [0:0]   ENABLE_MIDI     = 1'b0,
    parameter [0:0]   ENABLE_HUB_PRE  = 1'b1,
    parameter [0:0]   ENABLE_UART_DBG = 1'b0,
    parameter integer DBG_BAUD        = 115_200,
    parameter         INIT_HEX        = "rtl/usb_hid_host_fw.hex",
    parameter         MIN_ROM_HEX     = "rtl/usb_hid_host_min_rom.hex"
) (
    input  wire        usbclk,         // 48.000 MHz (MINIMAL=0) or 12.000 MHz (MINIMAL=1)
    input  wire        usbrst_n,       // Active-low synchronous reset

    // Direct 3.3V USB pins (split I/O for clean simulation & multi-vendor portability)
    input  wire        usb_dp_i,
    input  wire        usb_dm_i,
    output wire        usb_dp_o,
    output wire        usb_dm_o,
    output wire        usb_oe,

    // Device & Port Status
    output wire [3:0]  dev_connected,  // Bit i = device slot i enumerated
    output wire [2:0]  dev_type,       // 0=none,1=kbd,2=mouse,3=pad,4=xinput,5=midi,6=hub
    output wire [1:0]  dev_idx,        // Slot index (0..3) of latest report
    output wire        root_attached,  // Raw hardware root port attach
    output wire        dev_fs,         // Root port speed (1=FS 12M, 0=LS 1.5M)
    output wire        conerr,

    // Keyboard
    output wire        kbd_report,
    output wire [7:0]  kbd_modifiers,
    output wire [7:0]  kbd_key1, kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6,

    // Mouse
    output wire        mouse_report,
    output wire [7:0]  mouse_btn,
    output wire signed [11:0] mouse_dx,
    output wire signed [11:0] mouse_dy,
    output wire signed [7:0]  mouse_wheel,

    // Unified Gamepad / XInput
    output wire        pad_report,
    output wire [3:0]  pad_dpad,       // {up, down, left, right}
    output wire [11:0] pad_btns,       // {r3, l3, guide, start, select, rb, lb, y, x, b, a, extra}
    output wire signed [7:0] pad_lx, pad_ly, pad_rx, pad_ry,
    output wire [7:0]  pad_lt, pad_rt,
    input  wire [15:0] pad_rumble,     // {strong[7:0], weak[7:0]} for XInput (tie 0 if unused)

    // USB-MIDI (opt-in, ENABLE_MIDI=0 by default)
    output wire        midi_valid,
    output wire [31:0] midi_pkt,

    // Optional debug UART TX (ENABLE_UART_DBG=0 by default)
    output wire        dbg_uart_tx
);

    generate
        if (MINIMAL) begin : gen_minimal
            // =================================================================
            // Minimal Engine: Original UKP (12 MHz, USB 1.1 Low-Speed Only)
            // =================================================================
            wire       min_connected, min_report, min_conerr;
            wire [1:0] min_typ;
            wire [7:0] min_kmod, min_k1, min_k2, min_k3, min_k4;
            wire [7:0] min_mbtn;
            wire signed [7:0] min_mdx, min_mdy;
            wire       min_gl, min_gr, min_gu, min_gd;
            wire       min_ga, min_gb, min_gx, min_gy, min_gsel, min_gsta;

            usb_hid_host_min #(
                .ROM_HEX (MIN_ROM_HEX)
            ) u_min (
                .usbclk         (usbclk),
                .usbrst_n       (usbrst_n),
                .usb_dp_i       (usb_dp_i),
                .usb_dm_i       (usb_dm_i),
                .usb_dp_o       (usb_dp_o),
                .usb_dm_o       (usb_dm_o),
                .usb_oe         (usb_oe),
                .connected      (min_connected),
                .typ            (min_typ),
                .report         (min_report),
                .conerr         (min_conerr),
                .key_modifiers  (min_kmod),
                .key1           (min_k1),
                .key2           (min_k2),
                .key3           (min_k3),
                .key4           (min_k4),
                .mouse_btn      (min_mbtn),
                .mouse_dx       (min_mdx),
                .mouse_dy       (min_mdy),
                .game_l         (min_gl),
                .game_r         (min_gr),
                .game_u         (min_gu),
                .game_d         (min_gd),
                .game_a         (min_ga),
                .game_b         (min_gb),
                .game_x         (min_gx),
                .game_y         (min_gy),
                .game_sel       (min_gsel),
                .game_sta       (min_gsta),
                .dbg_hid_report ()
            );

            assign dev_connected = {3'b000, (min_typ != 2'd0)};
            assign dev_type      = {1'b0, min_typ};
            assign dev_idx       = 2'd0;
            assign root_attached = min_connected;
            assign dev_fs        = 1'b0;
            assign conerr        = min_conerr;

            assign kbd_report    = ENABLE_KBD ? (min_report && (min_typ == 2'd1)) : 1'b0;
            assign kbd_modifiers = ENABLE_KBD ? min_kmod : 8'd0;
            assign kbd_key1      = ENABLE_KBD ? min_k1   : 8'd0;
            assign kbd_key2      = ENABLE_KBD ? min_k2   : 8'd0;
            assign kbd_key3      = ENABLE_KBD ? min_k3   : 8'd0;
            assign kbd_key4      = ENABLE_KBD ? min_k4   : 8'd0;
            assign kbd_key5      = 8'd0;
            assign kbd_key6      = 8'd0;

            assign mouse_report  = ENABLE_MOUSE ? (min_report && (min_typ == 2'd2)) : 1'b0;
            assign mouse_btn     = ENABLE_MOUSE ? min_mbtn : 8'd0;
            assign mouse_dx      = ENABLE_MOUSE ? {{4{min_mdx[7]}}, min_mdx} : 12'sd0;
            assign mouse_dy      = ENABLE_MOUSE ? {{4{min_mdy[7]}}, min_mdy} : 12'sd0;
            assign mouse_wheel   = 8'sd0;

            assign pad_report    = ENABLE_GAMEPAD ? (min_report && (min_typ == 2'd3)) : 1'b0;
            assign pad_dpad      = ENABLE_GAMEPAD ? {min_gu, min_gd, min_gl, min_gr} : 4'd0;
            assign pad_btns      = ENABLE_GAMEPAD ? {3'b000, min_gsta, min_gsel, 2'b00, min_gy, min_gx, min_gb, min_ga, 1'b0} : 12'd0;
            assign pad_lx        = 8'sd0;
            assign pad_ly        = 8'sd0;
            assign pad_rx        = 8'sd0;
            assign pad_ry        = 8'sd0;
            assign pad_lt        = 8'd0;
            assign pad_rt        = 8'd0;

            assign midi_valid    = 1'b0;
            assign midi_pkt      = 32'd0;
            assign dbg_uart_tx   = 1'b1;

        end else begin : gen_advanced
            // =================================================================
            // Advanced Engine: SERV (W=1/4) + 8-bit BRAM + Fused usb_sie_phy
            // =================================================================
            localparam integer ADDR_W = $clog2(BRAM_KB * 1024);

            wire rst = ~usbrst_n;

            wire [31:0] ibus_adr, ibus_rdt;
            wire        ibus_cyc, ibus_ack;
            wire [31:0] dbus_adr, dbus_dat, dbus_rdt;
            wire [3:0]  dbus_sel;
            wire        dbus_we, dbus_cyc, dbus_ack;

            serv_rf_top #(
                .RESET_PC       (32'h0000_0000),
                .COMPRESSED     (COMPRESSED),
                .ALIGN          (COMPRESSED),
                .MDU            (1'b0),
                .PRE_REGISTER   (1),
                .RESET_STRATEGY ("MINI"),
                .DEBUG          (1'b0),
                .WITH_CSR       (0),
                .W              (CPU_W)
            ) u_cpu (
                .clk          (usbclk),
                .i_rst        (rst),
                .i_timer_irq  (1'b0),
                .o_ibus_adr   (ibus_adr),
                .o_ibus_cyc   (ibus_cyc),
                .i_ibus_rdt   (ibus_rdt),
                .i_ibus_ack   (ibus_ack),
                .o_dbus_adr   (dbus_adr),
                .o_dbus_dat   (dbus_dat),
                .o_dbus_sel   (dbus_sel),
                .o_dbus_we    (dbus_we),
                .o_dbus_cyc   (dbus_cyc),
                .i_dbus_rdt   (dbus_rdt),
                .i_dbus_ack   (dbus_ack),
                .o_ext_rs1    (),
                .o_ext_rs2    (),
                .o_ext_funct3 (),
                .i_ext_rd     (32'd0),
                .i_ext_ready  (1'b0),
                .o_mdu_valid  ()
            );

            wire              dma_req, dma_we, dma_ack;
            wire [ADDR_W-1:0] dma_addr;
            wire [7:0]        dma_wdata, dma_rdata;

            wire              mmio_sel, mmio_we;
            wire [31:0]       mmio_addr, mmio_wdata;

            wire is_sie  = (mmio_addr[29:28] == 2'b01);
            wire is_out  = (mmio_addr[29:28] == 2'b10);
            wire is_uart = (mmio_addr[29:28] == 2'b11);

            wire [31:0] sie_rdata, out_rdata, uart_rdata;
            wire [31:0] mmio_rdata = (ENABLE_UART_DBG && is_uart)                ? uart_rdata :
                                     (ENABLE_GAMEPAD && ENABLE_RUMBLE && is_out) ? out_rdata  :
                                                                                   sie_rdata;

            serv_8bit_bram #(
                .BRAM_KB  (BRAM_KB),
                .ADDR_W   (ADDR_W),
                .INIT_HEX (INIT_HEX)
            ) u_bram (
                .clk        (usbclk),
                .rst_n      (usbrst_n),
                .ibus_adr   (ibus_adr),
                .ibus_cyc   (ibus_cyc),
                .ibus_rdt   (ibus_rdt),
                .ibus_ack   (ibus_ack),
                .dbus_adr   (dbus_adr),
                .dbus_dat   (dbus_dat),
                .dbus_sel   (dbus_sel),
                .dbus_we    (dbus_we),
                .dbus_cyc   (dbus_cyc),
                .dbus_rdt   (dbus_rdt),
                .dbus_ack   (dbus_ack),
                .dma_req    (dma_req),
                .dma_we     (dma_we),
                .dma_addr   (dma_addr),
                .dma_wdata  (dma_wdata),
                .dma_rdata  (dma_rdata),
                .dma_ack    (dma_ack),
                .mmio_sel   (mmio_sel),
                .mmio_we    (mmio_we),
                .mmio_addr  (mmio_addr),
                .mmio_wdata (mmio_wdata),
                .mmio_rdata (mmio_rdata)
            );

            usb_sie_phy #(
                .ADDR_W         (ADDR_W),
                .ENABLE_HUB_PRE (ENABLE_HUB_PRE)
            ) u_sie_phy (
                .clk          (usbclk),
                .rst_n        (usbrst_n),
                .usb_dp_i     (usb_dp_i),
                .usb_dm_i     (usb_dm_i),
                .usb_dp_o     (usb_dp_o),
                .usb_dm_o     (usb_dm_o),
                .usb_oe       (usb_oe),
                .reg_sel      (mmio_sel && is_sie),
                .reg_we       (mmio_we),
                .reg_addr     (mmio_addr[3:2]),
                .reg_wdata    (mmio_wdata),
                .reg_rdata    (sie_rdata),
                .dma_req      (dma_req),
                .dma_we       (dma_we),
                .dma_addr     (dma_addr),
                .dma_wdata    (dma_wdata),
                .dma_rdata    (dma_rdata),
                .dma_ack      (dma_ack),
                .dev_attached (root_attached),
                .dev_fs       (dev_fs)
            );

            host_out_regs #(
                .ENABLE_KBD     (ENABLE_KBD),
                .ENABLE_MOUSE   (ENABLE_MOUSE),
                .ENABLE_GAMEPAD (ENABLE_GAMEPAD),
                .ENABLE_RUMBLE  (ENABLE_RUMBLE),
                .ENABLE_MIDI    (ENABLE_MIDI)
            ) u_out (
                .clk           (usbclk),
                .rst_n         (usbrst_n),
                .reg_sel       (mmio_sel && is_out),
                .reg_we        (mmio_we),
                .reg_addr      (mmio_addr[4:2]),
                .reg_wdata     (mmio_wdata),
                .reg_rdata     (out_rdata),
                .dev_connected (dev_connected),
                .dev_type      (dev_type),
                .dev_idx       (dev_idx),
                .conerr        (conerr),
                .kbd_report    (kbd_report),
                .kbd_modifiers (kbd_modifiers),
                .kbd_key1      (kbd_key1),
                .kbd_key2      (kbd_key2),
                .kbd_key3      (kbd_key3),
                .kbd_key4      (kbd_key4),
                .kbd_key5      (kbd_key5),
                .kbd_key6      (kbd_key6),
                .mouse_report  (mouse_report),
                .mouse_btn     (mouse_btn),
                .mouse_dx      (mouse_dx),
                .mouse_dy      (mouse_dy),
                .mouse_wheel   (mouse_wheel),
                .pad_report    (pad_report),
                .pad_dpad      (pad_dpad),
                .pad_btns      (pad_btns),
                .pad_lx        (pad_lx),
                .pad_ly        (pad_ly),
                .pad_rx        (pad_rx),
                .pad_ry        (pad_ry),
                .pad_lt        (pad_lt),
                .pad_rt        (pad_rt),
                .pad_rumble    (pad_rumble),
                .midi_valid    (midi_valid),
                .midi_pkt      (midi_pkt)
            );

            if (ENABLE_UART_DBG) begin : gen_uart
                wire uart_busy;
                uart_tx_mini #(
                    .CLK_FREQ  (48_000_000),
                    .BAUD_RATE (DBG_BAUD)
                ) u_uart (
                    .clk      (usbclk),
                    .rst_n    (usbrst_n),
                    .tx_data  (mmio_wdata[7:0]),
                    .tx_valid (mmio_sel && is_uart && mmio_we),
                    .tx_busy  (uart_busy),
                    .uart_tx  (dbg_uart_tx)
                );
                assign uart_rdata = {31'd0, uart_busy};
            end else begin : gen_no_uart
                assign dbg_uart_tx = 1'b1;
                assign uart_rdata  = 32'd0;
            end
        end
    endgenerate

endmodule
`default_nettype wire
