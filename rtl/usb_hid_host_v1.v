// usb_hid_host_v1.v : Drop-in v1 Port-Compatible Wrapper for Legacy Projects
//
// Exact port signature of usb_hid_host v1 (inout usb_dm/usb_dp, typ, report,
// key1..4, mouse_dx/dy, game_l/r/u/d/a/b/x/y/sel/sta, dbg_hid_report).
//
// Modes:
//   - MINIMAL=1 (default, usbclk = 12 MHz): 1:1 original UKP engine (~350 LUT4, LS-only)
//   - MINIMAL=0 (usbclk = 48 MHz):          Upgraded SERV+SIE engine (USB 2.0 FS+LS,
//                                           HID Report Desc parser, Xbox 360 / XInput)

`default_nettype none

module usb_hid_host_v1 #(
    parameter [0:0]   MINIMAL        = 1'b1,
    parameter integer BRAM_KB        = 8,
    parameter integer CPU_W          = 1,
    parameter [0:0]   COMPRESSED     = 1'b0,
    parameter [0:0]   ENABLE_KBD     = 1'b1,
    parameter [0:0]   ENABLE_MOUSE   = 1'b1,
    parameter [0:0]   ENABLE_GAMEPAD = 1'b1,
    parameter [0:0]   ENABLE_HUB_PRE = 1'b1,
    parameter         INIT_HEX       = "rtl/usb_hid_host_fw.hex",
    parameter         MIN_ROM_HEX    = "rtl/usb_hid_host_min_rom.hex"
) (
    input  wire        usbclk,         // 12 MHz (MINIMAL=1) or 48 MHz (MINIMAL=0)
    input  wire        usbrst_n,       // Active-low reset
    inout  wire        usb_dm,         // USB D-
    inout  wire        usb_dp,         // USB D+

    output wire [1:0]  typ,            // 0: none, 1: keyboard, 2: mouse, 3: gamepad/xinput
    output wire        report,         // 1-cycle pulse on new report
    output wire        conerr,         // Connection or protocol error

    // Keyboard
    output wire [7:0]  key_modifiers,
    output wire [7:0]  key1, key2, key3, key4,

    // Mouse
    output wire [7:0]  mouse_btn,
    output wire signed [7:0] mouse_dx,
    output wire signed [7:0] mouse_dy,

    // Gamepad
    output wire        game_l, game_r, game_u, game_d,
    output wire        game_a, game_b, game_x, game_y, game_sel, game_sta,

    // Debug
    output wire [63:0] dbg_hid_report
);

    wire usb_dp_o, usb_dm_o, usb_oe;
    assign usb_dp = usb_oe ? usb_dp_o : 1'bz;
    assign usb_dm = usb_oe ? usb_dm_o : 1'bz;

    generate
        if (MINIMAL) begin : gen_v1_min
            usb_hid_host_min #(
                .ROM_HEX (MIN_ROM_HEX)
            ) u_min (
                .usbclk         (usbclk),
                .usbrst_n       (usbrst_n),
                .usb_dp_i       (usb_dp),
                .usb_dm_i       (usb_dm),
                .usb_dp_o       (usb_dp_o),
                .usb_dm_o       (usb_dm_o),
                .usb_oe         (usb_oe),
                .connected      (),
                .typ            (typ),
                .report         (report),
                .conerr         (conerr),
                .key_modifiers  (key_modifiers),
                .key1           (key1),
                .key2           (key2),
                .key3           (key3),
                .key4           (key4),
                .mouse_btn      (mouse_btn),
                .mouse_dx       (mouse_dx),
                .mouse_dy       (mouse_dy),
                .game_l         (game_l),
                .game_r         (game_r),
                .game_u         (game_u),
                .game_d         (game_d),
                .game_a         (game_a),
                .game_b         (game_b),
                .game_x         (game_x),
                .game_y         (game_y),
                .game_sel       (game_sel),
                .game_sta       (game_sta),
                .dbg_hid_report (dbg_hid_report)
            );
        end else begin : gen_v1_adv
            wire [3:0]  dev_connected;
            wire [2:0]  dev_type;
            wire        kbd_report, mouse_report, pad_report;
            wire signed [11:0] mouse_dx12, mouse_dy12;
            wire [3:0]  pad_dpad;
            wire [11:0] pad_btns;
            wire signed [7:0] pad_lx, pad_ly, pad_rx, pad_ry;
            wire [7:0]  pad_lt, pad_rt;

            usb_hid_host #(
                .MINIMAL         (1'b0),
                .BRAM_KB         (BRAM_KB),
                .CPU_W           (CPU_W),
                .COMPRESSED      (COMPRESSED),
                .ENABLE_KBD      (ENABLE_KBD),
                .ENABLE_MOUSE    (ENABLE_MOUSE),
                .ENABLE_GAMEPAD  (ENABLE_GAMEPAD),
                .ENABLE_RUMBLE   (1'b0),
                .ENABLE_MIDI     (1'b0),
                .ENABLE_HUB_PRE  (ENABLE_HUB_PRE),
                .ENABLE_UART_DBG (1'b0),
                .INIT_HEX        (INIT_HEX)
            ) u_core (
                .usbclk        (usbclk),
                .usbrst_n      (usbrst_n),
                .usb_dp_i      (usb_dp),
                .usb_dm_i      (usb_dm),
                .usb_dp_o      (usb_dp_o),
                .usb_dm_o      (usb_dm_o),
                .usb_oe        (usb_oe),
                .dev_connected (dev_connected),
                .dev_type      (dev_type),
                .dev_idx       (),
                .root_attached (),
                .dev_fs        (),
                .conerr        (conerr),
                .kbd_report    (kbd_report),
                .kbd_modifiers (key_modifiers),
                .kbd_key1      (key1),
                .kbd_key2      (key2),
                .kbd_key3      (key3),
                .kbd_key4      (key4),
                .kbd_key5      (),
                .kbd_key6      (),
                .mouse_report  (mouse_report),
                .mouse_btn     (mouse_btn),
                .mouse_dx      (mouse_dx12),
                .mouse_dy      (mouse_dy12),
                .mouse_wheel   (),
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
                .midi_valid    (),
                .midi_pkt      (),
                .dbg_uart_tx   ()
            );

            assign typ = (dev_connected == 4'd0) ? 2'd0 :
                         (dev_type == 3'd1)      ? 2'd1 :
                         (dev_type == 3'd2)      ? 2'd2 :
                         (dev_type == 3'd3 || dev_type == 3'd4) ? 2'd3 : 2'd0;

            assign report = kbd_report | mouse_report | pad_report;

            assign mouse_dx = (mouse_dx12 > 12'sd127)  ?  8'sd127 :
                              (mouse_dx12 < -12'sd128) ? -8'sd128 : mouse_dx12[7:0];
            assign mouse_dy = (mouse_dy12 > 12'sd127)  ?  8'sd127 :
                              (mouse_dy12 < -12'sd128) ? -8'sd128 : mouse_dy12[7:0];

            assign game_u   = pad_dpad[3] | (pad_ly < -8'sd64);
            assign game_d   = pad_dpad[2] | (pad_ly >  8'sd64);
            assign game_l   = pad_dpad[1] | (pad_lx < -8'sd64);
            assign game_r   = pad_dpad[0] | (pad_lx >  8'sd64);
            assign game_a   = pad_btns[1] | pad_btns[0];
            assign game_b   = pad_btns[2];
            assign game_x   = pad_btns[3];
            assign game_y   = pad_btns[4];
            assign game_sel = pad_btns[7];
            assign game_sta = pad_btns[8];

            assign dbg_hid_report = {pad_rt, pad_lt, pad_ry, pad_rx, pad_btns, pad_dpad, pad_ly, pad_lx};
        end
    endgenerate

endmodule
`default_nettype wire
