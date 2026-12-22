// top.v : Tang Nano 20K (GW2AR-18) demo wrapper for usb_hid_host2
// Pin-for-pin compatible with original usb_hid_host (usbdp=41, usbdm=42).
//
// 6 onboard active-low LEDs:
//   led[0] : 1 Hz heartbeat
//   led[1] : USB root port attached
//   led[2] : Full-Speed (12 Mbps) indicator
//   led[3] : Any USB device enumerated (|dev_connected)
//   led[4] : Live HID / XInput / MIDI report pulse (150 ms stretch)
//   led[5] : Connection / protocol error (conerr)

`default_nettype none

module usb_hid_host_nano20k (
    input  wire       sys_clk,    // 27 MHz crystal (pin 4)
    input  wire       s1,         // Active-high reset button (pin 88)
    input  wire       UART_RXD,   // Pin 70
    output wire       UART_TXD,   // Pin 69
    inout  wire       usbdp,      // Pin 41 (D+)
    inout  wire       usbdm,      // Pin 42 (D-)
    output wire [5:0] led         // Pins 15..20 (active-low)
);

    wire clk_48m, pll_lock;
    gowin_pll_48m u_pll (
        .clkin  (sys_clk),
        .reset  (1'b0),
        .clkout (clk_48m),
        .lock   (pll_lock)
    );

    reg [1:0]  s1_sync = 2'b00;
    reg [15:0] por_cnt = 16'd0;
    always @(posedge clk_48m) begin
        s1_sync <= {s1_sync[0], s1};
        if (!pll_lock || s1_sync[1])
            por_cnt <= 16'd0;
        else if (!por_cnt[15])
            por_cnt <= por_cnt + 16'd1;
    end
    wire rst_n = por_cnt[15];

    wire usb_dp_o, usb_dm_o, usb_oe;
    assign usbdp = usb_oe ? usb_dp_o : 1'bz;
    assign usbdm = usb_oe ? usb_dm_o : 1'bz;

    wire [3:0] dev_connected;
    wire       root_attached, dev_fs, conerr;
    wire       kbd_report, mouse_report, pad_report, midi_valid;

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
        .dev_type      (),
        .dev_idx       (),
        .root_attached (root_attached),
        .dev_fs        (dev_fs),
        .conerr        (conerr),
        .kbd_report    (kbd_report),
        .kbd_modifiers (),
        .kbd_key1      (),
        .kbd_key2      (),
        .kbd_key3      (),
        .kbd_key4      (),
        .kbd_key5      (),
        .kbd_key6      (),
        .mouse_report  (mouse_report),
        .mouse_btn     (),
        .mouse_dx      (),
        .mouse_dy      (),
        .mouse_wheel   (),
        .pad_report    (pad_report),
        .pad_dpad      (),
        .pad_btns      (),
        .pad_lx        (),
        .pad_ly        (),
        .pad_rx        (),
        .pad_ry        (),
        .pad_lt        (),
        .pad_rt        (),
        .pad_rumble    (16'd0),
        .midi_valid    (midi_valid),
        .midi_pkt      (),
        .dbg_uart_tx   (UART_TXD)
    );

    reg [24:0] hb_cnt  = 25'd0;
    wire       led_tick = (hb_cnt[20:0] == 21'd0);
    reg [1:0]  act_led = 2'd0;
    always @(posedge clk_48m) begin
        hb_cnt <= hb_cnt + 25'd1;
        if (kbd_report | mouse_report | pad_report | midi_valid)
            act_led <= 2'd3;
        else if (led_tick && act_led != 2'd0)
            act_led <= act_led - 2'd1;
    end

    assign led[0] = ~hb_cnt[24];
    assign led[1] = ~root_attached;
    assign led[2] = ~(root_attached & dev_fs);
    assign led[3] = ~(|dev_connected);
    assign led[4] = ~(|act_led);
    assign led[5] = ~conerr;

endmodule
`default_nettype wire
