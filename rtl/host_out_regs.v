// host_out_regs.v : Parameterized FPGA output registers for usb_hid_host2
// Unused device classes (ENABLE_* = 0) synthesize to 0 FFs and 0 LUTs.

`default_nettype none

module host_out_regs #(
    parameter [0:0] ENABLE_KBD     = 1'b1,
    parameter [0:0] ENABLE_MOUSE   = 1'b1,
    parameter [0:0] ENABLE_GAMEPAD = 1'b1,
    parameter [0:0] ENABLE_RUMBLE  = 1'b1,
    parameter [0:0] ENABLE_MIDI    = 1'b0
) (
    input  wire        clk,
    input  wire        rst_n,

    // MMIO interface (0x2000_0000 .. 0x2000_001F)
    input  wire        reg_sel,
    input  wire        reg_we,
    input  wire [4:2]  reg_addr,
    input  wire [31:0] reg_wdata,
    output wire [31:0] reg_rdata,

    // Common device status
    output reg  [3:0]  dev_connected,
    output reg  [2:0]  dev_type,
    output reg  [1:0]  dev_idx,
    output reg         conerr,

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
    output wire [3:0]  pad_dpad,
    output wire [11:0] pad_btns,
    output wire signed [7:0] pad_lx, pad_ly, pad_rx, pad_ry,
    output wire [7:0]  pad_lt, pad_rt,
    input  wire [15:0] pad_rumble,

    // USB-MIDI
    output wire        midi_valid,
    output wire [31:0] midi_pkt
);

    // Common status register (0x2000_0000)
    always @(posedge clk) begin
        if (!rst_n) begin
            dev_connected <= 4'd0;
            dev_type      <= 3'd0;
            dev_idx       <= 2'd0;
            conerr        <= 1'b0;
        end else if (reg_sel && reg_we && reg_addr == 3'h0) begin
            dev_connected <= reg_wdata[3:0];
            dev_type      <= reg_wdata[6:4];
            dev_idx       <= reg_wdata[8:7];
            conerr        <= reg_wdata[9];
        end
    end

    // Keyboard (0x04, 0x08)
    generate
        if (ENABLE_KBD) begin : gen_kbd
            reg [31:0] kbd0;
            reg [23:0] kbd1;
            reg        kbd_rep_r;
            always @(posedge clk) begin
                if (!rst_n) begin
                    kbd0      <= 32'd0;
                    kbd1      <= 24'd0;
                    kbd_rep_r <= 1'b0;
                end else begin
                    kbd_rep_r <= 1'b0;
                    if (reg_sel && reg_we) begin
                        if (reg_addr == 3'h1) kbd0 <= reg_wdata;
                        if (reg_addr == 3'h2) begin
                            kbd1      <= reg_wdata[23:0];
                            kbd_rep_r <= 1'b1;
                        end
                    end
                end
            end
            assign kbd_report    = kbd_rep_r;
            assign kbd_modifiers = kbd0[7:0];
            assign kbd_key1      = kbd0[15:8];
            assign kbd_key2      = kbd0[23:16];
            assign kbd_key3      = kbd0[31:24];
            assign kbd_key4      = kbd1[7:0];
            assign kbd_key5      = kbd1[15:8];
            assign kbd_key6      = kbd1[23:16];
        end else begin : gen_no_kbd
            assign kbd_report    = 1'b0;
            assign kbd_modifiers = 8'd0;
            assign kbd_key1      = 8'd0;
            assign kbd_key2      = 8'd0;
            assign kbd_key3      = 8'd0;
            assign kbd_key4      = 8'd0;
            assign kbd_key5      = 8'd0;
            assign kbd_key6      = 8'd0;
        end
    endgenerate

    // Mouse (0x0C, 0x10)
    generate
        if (ENABLE_MOUSE) begin : gen_mouse
            reg [31:0] m0;
            reg [7:0]  m1;
            reg        m_rep_r;
            always @(posedge clk) begin
                if (!rst_n) begin
                    m0      <= 32'd0;
                    m1      <= 8'd0;
                    m_rep_r <= 1'b0;
                end else begin
                    m_rep_r <= 1'b0;
                    if (reg_sel && reg_we) begin
                        if (reg_addr == 3'h3) m0 <= reg_wdata;
                        if (reg_addr == 3'h4) begin
                            m1      <= reg_wdata[7:0];
                            m_rep_r <= 1'b1;
                        end
                    end
                end
            end
            assign mouse_report = m_rep_r;
            assign mouse_btn    = m0[7:0];
            assign mouse_dx     = m0[19:8];
            assign mouse_dy     = m0[31:20];
            assign mouse_wheel  = m1;
        end else begin : gen_no_mouse
            assign mouse_report = 1'b0;
            assign mouse_btn    = 8'd0;
            assign mouse_dx     = 12'sd0;
            assign mouse_dy     = 12'sd0;
            assign mouse_wheel  = 8'sd0;
        end
    endgenerate

    // Unified Gamepad / XInput (0x14, 0x18)
    generate
        if (ENABLE_GAMEPAD) begin : gen_pad
            reg [31:0] p0, p1;
            reg        p_rep_r;
            always @(posedge clk) begin
                if (!rst_n) begin
                    p0      <= 32'd0;
                    p1      <= 32'd0;
                    p_rep_r <= 1'b0;
                end else begin
                    p_rep_r <= 1'b0;
                    if (reg_sel && reg_we) begin
                        if (reg_addr == 3'h5) p0 <= reg_wdata;
                        if (reg_addr == 3'h6) begin
                            p1      <= reg_wdata;
                            p_rep_r <= 1'b1;
                        end
                    end
                end
            end
            assign pad_report = p_rep_r;
            assign pad_lx     = p0[7:0];
            assign pad_ly     = p0[15:8];
            assign pad_dpad   = p0[19:16];
            assign pad_btns   = p0[31:20];
            assign pad_rx     = p1[7:0];
            assign pad_ry     = p1[15:8];
            assign pad_lt     = p1[23:16];
            assign pad_rt     = p1[31:24];
        end else begin : gen_no_pad
            assign pad_report = 1'b0;
            assign pad_dpad   = 4'd0;
            assign pad_btns   = 12'd0;
            assign pad_lx     = 8'sd0;
            assign pad_ly     = 8'sd0;
            assign pad_rx     = 8'sd0;
            assign pad_ry     = 8'sd0;
            assign pad_lt     = 8'd0;
            assign pad_rt     = 8'd0;
        end
    endgenerate

    // USB-MIDI (0x1C)
    generate
        if (ENABLE_MIDI) begin : gen_midi
            reg [31:0] midi_r;
            reg        midi_v_r;
            always @(posedge clk) begin
                if (!rst_n) begin
                    midi_r   <= 32'd0;
                    midi_v_r <= 1'b0;
                end else begin
                    midi_v_r <= 1'b0;
                    if (reg_sel && reg_we && reg_addr == 3'h7) begin
                        midi_r   <= reg_wdata;
                        midi_v_r <= 1'b1;
                    end
                end
            end
            assign midi_valid = midi_v_r;
            assign midi_pkt   = midi_r;
        end else begin : gen_no_midi
            assign midi_valid = 1'b0;
            assign midi_pkt   = 32'd0;
        end
    endgenerate

    // Combinational MMIO readback (pad_rumble on 0x18)
    assign reg_rdata = (ENABLE_GAMEPAD && ENABLE_RUMBLE && reg_addr == 3'h6) ? {16'd0, pad_rumble} : 32'd0;

endmodule
`default_nettype wire
