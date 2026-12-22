// top.v : Tang Console 60K (GW5AT-60B) demo wrapper for usb_hid_host2
//
// PMOD0 8-LED bar (active-low):
//   led[0] : 1 Hz heartbeat
//   led[1] : USB root port attached
//   led[2] : Full-Speed (12 Mbps) indicator
//   led[3] : Any USB device enumerated (|dev_connected)
//   led[4] : Keyboard report activity (150 ms pulse stretch)
//   led[5] : Mouse report activity (150 ms pulse stretch)
//   led[6] : Gamepad / XInput report activity (150 ms pulse stretch)
//   led[7] : USB-MIDI activity pulse OR conerr

`default_nettype none

module usb_hid_host_console60k (
    input  wire       sys_clk,    // 50 MHz crystal (V22)
    input  wire       s0,         // Active-low reset button (AA13, LVCMOS15)
    input  wire       UART_RXD,   // V14 (unused, TX-only debug UART)
    output wire       UART_TXD,   // U15 -> BL616 /dev/ttyUSB1 @ 115200 8N1
    inout  wire       usbdp,      // Bottom-left USB D+ (H13)
    inout  wire       usbdm,      // Bottom-left USB D- (G13)
    output wire [7:0] led         // Upper PMOD0 8 active-low LEDs
);

    wire clk_48m, pll_lock;
    gowin_pll_usb u_pll (
        .clkin   (sys_clk),
        .reset   (1'b0),
        .clk_48m (clk_48m),
        .lock    (pll_lock)
    );

    // Synchronize active-low reset button + power-on reset until PLL locks
    reg [1:0]  s0_sync = 2'b11;
    reg [15:0] por_cnt = 16'd0;
    always @(posedge clk_48m) begin
        s0_sync <= {s0_sync[0], s0};
        if (!pll_lock || !s0_sync[1])
            por_cnt <= 16'd0;
        else if (!por_cnt[15])
            por_cnt <= por_cnt + 16'd1;
    end
    wire rst_n = por_cnt[15];

    // Bidirectional USB pins
    wire usb_dp_o, usb_dm_o, usb_oe;
    assign usbdp = usb_oe ? usb_dp_o : 1'bz;
    assign usbdm = usb_oe ? usb_dm_o : 1'bz;

    // Host core outputs
    wire [3:0]  dev_connected;
    wire [2:0]  dev_type;
    wire [1:0]  dev_idx;
    wire        root_attached, dev_fs, conerr;

    wire        kbd_report;
    wire [7:0]  kbd_modifiers, kbd_key1, kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6;

    wire        mouse_report;
    wire [7:0]  mouse_btn;
    wire signed [11:0] mouse_dx, mouse_dy;
    wire signed [7:0]  mouse_wheel;

    wire        pad_report;
    wire [3:0]  pad_dpad;
    wire [11:0] pad_btns;
    wire signed [7:0] pad_lx, pad_ly, pad_rx, pad_ry;
    wire [7:0]  pad_lt, pad_rt;

    wire        midi_valid;
    wire [31:0] midi_pkt;

    usb_hid_host #(
        .MINIMAL         (1'b0),
        .BRAM_KB         (8),
        .CPU_W           (1),
        .COMPRESSED      (1'b1),
        .ENABLE_KBD      (1'b1),
        .ENABLE_MOUSE    (1'b1),
        .ENABLE_GAMEPAD  (1'b1),
        .ENABLE_RUMBLE   (1'b1),
        .ENABLE_MIDI     (1'b1),
        .ENABLE_HUB_PRE  (1'b1),
        .ENABLE_UART_DBG (1'b1),
        .DBG_BAUD        (115_200),
        .INIT_HEX        ("build/fw.hex")
    ) u_host (
        .usbclk        (clk_48m),
        .usbrst_n      (rst_n),
        .usb_dp_i      (usbdp),
        .usb_dm_i      (usbdm),
        .usb_dp_o      (usb_dp_o),
        .usb_dm_o      (usb_dm_o),
        .usb_oe        (usb_oe),
        .dev_connected (dev_connected),
        .dev_type      (dev_type),
        .dev_idx       (dev_idx),
        .root_attached (root_attached),
        .dev_fs        (dev_fs),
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
        .pad_rumble    (16'd0),
        .midi_valid    (midi_valid),
        .midi_pkt      (midi_pkt),
        .dbg_uart_tx   (UART_TXD)
    );

    // Heartbeat & ~130 ms LED activity pulse stretchers (4x 2-bit counters ticked by hb_cnt[20:0]==0)
    reg [24:0] hb_cnt = 25'd0;
    wire       led_tick = (hb_cnt[20:0] == 21'd0); // ~22.9 Hz (43.7 ms/tick)
    reg [1:0]  kbd_led  = 2'd0;
    reg [1:0]  mse_led  = 2'd0;
    reg [1:0]  pad_led  = 2'd0;
    reg [1:0]  midi_led = 2'd0;

    always @(posedge clk_48m) begin
        hb_cnt <= hb_cnt + 25'd1;
        if (kbd_report)                      kbd_led  <= 2'd3;
        else if (led_tick && kbd_led != 0)   kbd_led  <= kbd_led - 2'd1;

        if (mouse_report)                    mse_led  <= 2'd3;
        else if (led_tick && mse_led != 0)   mse_led  <= mse_led - 2'd1;

        if (pad_report)                      pad_led  <= 2'd3;
        else if (led_tick && pad_led != 0)   pad_led  <= pad_led - 2'd1;

        if (midi_valid)                      midi_led <= 2'd3;
        else if (led_tick && midi_led != 0)  midi_led <= midi_led - 2'd1;
    end

    // Active-low LEDs (0 = ON, 1 = OFF)
    assign led[0] = ~hb_cnt[24];
    assign led[1] = ~root_attached;
    assign led[2] = ~(root_attached & dev_fs);
    assign led[3] = ~(|dev_connected);
    assign led[4] = ~(|kbd_led);
    assign led[5] = ~(|mse_led);
    assign led[6] = ~(|pad_led);
    assign led[7] = ~((|midi_led) | conerr);

endmodule
`default_nettype wire
