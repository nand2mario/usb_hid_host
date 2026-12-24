// usb_hid_host_min.v : Minimal USB 1.1 Low-Speed HID Host Core (Original UKP Engine)
//
// Based on usb_hid_host v1 by nand2mario (8/2023) and hi631.
// Supports Low-Speed (1.5 Mbps) Boot Keyboard, Mouse, and basic Gamepad directly on a
// 12.000 MHz usbclk (~350 LUT4 + 1 small 536x4-bit ROM, no RISC-V toolchain needed).
//
// Refactored for 4-vendor Verilog-2001 portability and split USB I/O (usb_dp_i/o, usb_oe).

`default_nettype none

module usb_hid_host_min #(
    parameter ROM_HEX = "rtl/usb_hid_host_min_rom.hex"
) (
    input  wire        usbclk,         // 12.000 MHz clock
    input  wire        usbrst_n,       // Active-low reset

    // Split 3.3V USB pins
    input  wire        usb_dp_i,
    input  wire        usb_dm_i,
    output wire        usb_dp_o,
    output wire        usb_dm_o,
    output wire        usb_oe,

    // Device status
    output wire        connected,
    output reg  [1:0]  typ,            // 0: none, 1: keyboard, 2: mouse, 3: gamepad
    output reg         report,         // 1-cycle pulse on new HID report
    output wire        conerr,         // Connection or protocol error

    // Keyboard
    output reg  [7:0]  key_modifiers,
    output reg  [7:0]  key1, key2, key3, key4,

    // Mouse
    output reg  [7:0]  mouse_btn,      // {5'bx, middle, right, left}
    output reg  signed [7:0] mouse_dx, // Signed 8-bit, cleared after report pulse
    output reg  signed [7:0] mouse_dy, // Signed 8-bit, cleared after report pulse

    // Gamepad
    output reg         game_l, game_r, game_u, game_d,
    output reg         game_a, game_b, game_x, game_y, game_sel, game_sta,

    // Debug
    output wire [63:0] dbg_hid_report
);

    wire       data_rdy;
    wire       data_strobe;
    wire [7:0] ukpdat;
    reg  [7:0] regs [0:6];             // 0:VID_L,1:VID_H,2:PID_L,3:PID_H,4:CLASS,5:SUBCLASS,6:PROTO
    wire       save;
    wire [3:0] save_r;
    wire [3:0] save_b;
    wire       packet_valid;

    usb_hid_host_min_ukp #(
        .ROM_HEX (ROM_HEX)
    ) u_ukp (
        .usbrst_n     (usbrst_n),
        .usbclk       (usbclk),
        .usb_dp_i     (usb_dp_i),
        .usb_dm_i     (usb_dm_i),
        .usb_dp_o     (usb_dp_o),
        .usb_dm_o     (usb_dm_o),
        .usb_oe       (usb_oe),
        .ukprdy       (data_rdy),
        .ukpstb       (data_strobe),
        .ukpdat       (ukpdat),
        .save         (save),
        .save_r       (save_r),
        .save_b       (save_b),
        .connected    (connected),
        .conerr       (conerr),
        .packet_valid (packet_valid)
    );

    reg [3:0] rcvct;
    reg       data_strobe_r;
    reg [7:0] dat [0:7];
    assign dbg_hid_report = {dat[7], dat[6], dat[5], dat[4], dat[3], dat[2], dat[1], dat[0]};

    always @(posedge usbclk) begin : process_in_data
        data_strobe_r <= data_strobe;
        report        <= 1'b0;
        if (report == 1'b1) begin
            mouse_dx <= 8'sd0;
            mouse_dy <= 8'sd0;
        end
        if (~usbrst_n) begin
            rcvct         <= 4'd0;
            key_modifiers <= 8'd0;
            key1          <= 8'd0;
            key2          <= 8'd0;
            key3          <= 8'd0;
            key4          <= 8'd0;
            mouse_btn     <= 8'd0;
            mouse_dx      <= 8'sd0;
            mouse_dy      <= 8'sd0;
            game_l        <= 1'b0;
            game_r        <= 1'b0;
            game_u        <= 1'b0;
            game_d        <= 1'b0;
            game_a        <= 1'b0;
            game_b        <= 1'b0;
            game_x        <= 1'b0;
            game_y        <= 1'b0;
            game_sel      <= 1'b0;
            game_sta      <= 1'b0;
        end else begin
            if (~data_rdy) begin
                rcvct <= 4'd0;
            end else if (data_strobe && ~data_strobe_r) begin
                dat[rcvct[2:0]] <= ukpdat;
                rcvct <= rcvct + 4'd1;
            end

            // Decode and emit report only after CRC16 passes on a connected device
            if (packet_valid && connected && typ != 2'd0) begin
                if (typ == 2'd1) begin          // keyboard
                    key_modifiers <= dat[0];
                    key1          <= dat[2];
                    key2          <= dat[3];
                    key3          <= dat[4];
                    key4          <= dat[5];
                end else if (typ == 2'd2) begin // mouse
                    mouse_btn <= dat[0];
                    mouse_dx  <= dat[1];
                    mouse_dy  <= dat[2];
                end else if (typ == 2'd3) begin // gamepad
                    if (dat[0][1:0] != 2'b10) begin
                        game_l <= (dat[0] == 8'h00) || (dat[3][7:6] == 2'b00);
                        game_r <= (dat[0] == 8'hff) || (dat[3][7:6] == 2'b11);
                        game_u <= (dat[1] == 8'h00) || (dat[4][7:6] == 2'b00);
                        game_d <= (dat[1] == 8'hff) || (dat[4][7:6] == 2'b11);
                        game_x <= dat[5][4];
                        game_a <= dat[5][5];
                        game_b <= dat[5][6];
                        game_y <= dat[5][7];
                        game_sel <= dat[6][4];
                        game_sta <= dat[6][5];
                    end else begin
                        // DualShock2 adapter auxiliary record (d[0][1:0] == 2'b10)
                        if (dat[0] == 8'h00) {game_l, game_r} <= 2'b10;
                        if (dat[0] == 8'hff) {game_l, game_r} <= 2'b01;
                        if (dat[1] == 8'h00) {game_u, game_d} <= 2'b10;
                        if (dat[1] == 8'hff) {game_u, game_d} <= 2'b01;
                    end
                end
                report <= 1'b1;
            end
        end
    end

    reg save_delayed;
    reg connected_r;
    always @(posedge usbclk) begin : response_recognition
        if (~usbrst_n) begin
            save_delayed <= 1'b0;
            connected_r  <= 1'b0;
            typ          <= 2'd0;
        end else begin
            save_delayed <= save;
            if (save) begin
                regs[save_r[2:0]] <= dat[save_b[2:0]];
            end else if (save_delayed && ~save && save_r == 4'd6) begin
                if (regs[4] == 8'd3) begin
                    if (regs[5] == 8'd1)
                        typ <= (regs[6] == 8'd1) ? 2'd1 : 2'd2;
                    else
                        typ <= 2'd3;
                end else begin
                    typ <= 2'd0;
                end
            end
            connected_r <= connected;
            if (~connected & connected_r) typ <= 2'd0;
        end
    end

endmodule

module usb_hid_host_min_rom #(
    parameter ROM_HEX = "rtl/usb_hid_host_min_rom.hex"
) (
    input  wire        clk,
    input  wire [13:0] adr,
    output reg  [3:0]  data
);
    reg [3:0] mem [0:699];
    initial $readmemh(ROM_HEX, mem);
    always @(posedge clk) data <= mem[adr[9:0]];
endmodule

module usb_hid_host_min_ukp #(
    parameter ROM_HEX = "rtl/usb_hid_host_min_rom.hex"
) (
    input  wire       usbrst_n,
    input  wire       usbclk,          // 12.000 MHz clock
    input  wire       usb_dp_i,
    input  wire       usb_dm_i,
    output wire       usb_dp_o,
    output wire       usb_dm_o,
    output wire       usb_oe,
    output reg        ukprdy,          // data frame is outputting
    output wire       ukpstb,          // strobe for a byte within the frame
    output reg  [7:0] ukpdat,          // output data when ukpstb=1
    output reg        save,            // save: regs[save_r] <= dat[save_b]
    output reg  [3:0] save_r, save_b,
    output reg        connected,
    output wire       conerr,
    output reg        packet_valid     // 1-cycle pulse after valid DATA packet (CRC16 OK)
);

    localparam [3:0]
        S_OPCODE  = 4'd0,
        S_LDI0    = 4'd1,
        S_LDI1    = 4'd2,
        S_B0      = 4'd3,
        S_B1      = 4'd4,
        S_B2      = 4'd5,
        S_S0      = 4'd6,
        S_S1      = 4'd7,
        S_S2      = 4'd8,
        S_TOGGLE0 = 4'd9,
        S_TOGGLE1 = 4'd10;

    wire [3:0] inst;
    reg  [3:0] insth;
    wire       sample;
    reg  [1:0] dp_sync, dm_sync;
    wire       dpi = dp_sync[1];
    wire       dmi = dm_sync[1];
    reg        ukprdyd;
    reg        nakd;
    reg        inst_ready = 1'b0, up = 1'b0, um = 1'b0, cond = 1'b0, nak = 1'b0, dmis = 1'b0;
    reg        ug, nrzon;
    reg        bank = 1'b0, record1 = 1'b0;
    reg  [1:0] mbit = 2'd0;
    reg  [3:0] state = 4'd0;
    reg  [7:0] wk = 8'd0;
    reg  [7:0] sb = 8'd0;
    reg  [3:0] sadr;
    reg  [13:0] pc = 14'd0, wpc;
    reg  [2:0] timing = 3'd0;
    reg  [3:0] lb4 = 4'd0, lb4w;
    reg  [13:0] interval = 14'd0;
    reg  [6:0] bitadr = 7'd0;
    reg  [7:0] data = 8'd0;
    reg  [2:0] nrztxct, nrzrxct;
    reg        dmid;
    reg  [23:0] conct;
    reg  [15:0] crc16_rx = 16'hFFFF;
    wire        decoded_bit = dmis ~^ dmi;
    wire        crc16_fb    = crc16_rx[0] ^ decoded_bit;

`ifdef SIM_FAST
    wire interval_cy = (interval == 14'd80);
`else
    wire interval_cy = (interval == 14'd12001);
`endif
    wire next = ~(state == S_OPCODE & (
        (inst == 4'd2) & dmi |
        ((inst == 4'd4) || (inst == 4'd5)) & (timing != 3'd0) |
        (inst == 4'd13) & (~sample | (dpi | dmi) & (wk != 8'd1)) |
        (inst == 4'd14) & ~interval_cy
    ));
    wire branch = (state == S_B1) & cond;
    wire retpc  = (state == S_OPCODE) && (inst == 4'd7);
    wire jmppc  = (state == S_OPCODE) && (inst == 4'd15);
    wire dbit   = sb[7 - sadr[2:0]];
    wire record;

    assign conerr = conct[23] || ~usbrst_n;

    usb_hid_host_min_rom #(
        .ROM_HEX (ROM_HEX)
    ) u_ukprom (
        .clk  (usbclk),
        .adr  (pc),
        .data (inst)
    );

    always @(posedge usbclk) begin
        if (~usbrst_n) begin
            pc         <= 14'd0;
            connected  <= 1'b0;
            cond       <= 1'b0;
            inst_ready <= 1'b0;
            state      <= S_OPCODE;
            timing     <= 3'd0;
            mbit       <= 2'd0;
            bitadr       <= 7'd0;
            nak          <= 1'b1;
            ug           <= 1'b0;
            ukprdy       <= 1'b0;
            save         <= 1'b0;
            conct        <= 24'd0;
            dp_sync      <= 2'b00;
            dm_sync      <= 2'b00;
            crc16_rx     <= 16'hFFFF;
            packet_valid <= 1'b0;
        end else begin
            dp_sync      <= {dp_sync[0], usb_dp_i};
            dm_sync      <= {dm_sync[0], usb_dm_i};
            save         <= 1'b0;
            packet_valid <= 1'b0;
            if (inst_ready) begin
                case (state)
                    S_OPCODE: begin
                        insth <= inst;
                        if (inst == 4'd1) state <= S_LDI0;
                        if (inst == 4'd3) begin sadr <= 4'd3; state <= S_S0; end
                        if (inst == 4'd4) begin ug <= 1'b1; up <= 1'b0; um <= 1'b0; end
                        if (inst == 4'd5) begin ug <= 1'b0; end
                        if (inst == 4'd6) begin sadr <= 4'd7; state <= S_S0; end
                        if (inst[3:2] == 2'b10) begin
                            state <= S_B0;
                            case (inst[1:0])
                                2'b00: cond <= ~dmi;
                                2'b01: cond <= connected;
                                2'b10: cond <= nak;
                                2'b11: cond <= (wk != 8'd1);
                            endcase
                        end
                        if ((inst == 4'd11) | ((inst == 4'd13) & sample)) wk <= wk - 8'd1;
                        if (inst == 4'd15) begin state <= S_B2; cond <= 1'b1; end
                        if (inst == 4'd12) state <= S_TOGGLE0;
                    end
                    S_LDI0: begin wk[3:0] <= inst; state <= S_LDI1; end
                    S_LDI1: begin wk[7:4] <= inst; state <= S_OPCODE; end
                    S_B2:   begin lb4w    <= inst; state <= S_B0; end
                    S_B0:   begin lb4     <= inst; state <= S_B1; end
                    S_B1:   state <= S_OPCODE;
                    S_S0:   begin sb[3:0] <= inst; state <= S_S1; end
                    S_S1:   begin sb[7:4] <= inst; state <= S_S2; mbit <= 2'd1; end
                    S_TOGGLE0: begin
                        if (inst == 4'd15) connected <= ~connected;
                        else               save_r    <= inst;
                        state <= S_TOGGLE1;
                    end
                    S_TOGGLE1: begin
                        if (inst != 4'd15) begin
                            save_b <= inst;
                            save   <= 1'b1;
                        end
                        state <= S_OPCODE;
                    end
                    default: ;
                endcase
                if (mbit == 2'd0) begin
                    if (jmppc) wpc <= pc + 14'd4;
                    if (next | branch | retpc) begin
                        if (retpc)
                            pc <= wpc;
                        else if (branch) begin
                            if (insth == 4'd15)
                                pc <= {inst, lb4, lb4w, 2'b00};
                            else
                                pc <= {4'b0000, inst, lb4, 2'b00};
                        end else begin
                            pc <= pc + 14'd1;
                        end
                        inst_ready <= 1'b0;
                    end
                end
            end else begin
                inst_ready <= 1'b1;
            end

            // bit transmission (out4/outb)
            if (mbit == 2'd1 && timing == 3'd0) begin
                if (ug == 1'b0) nrztxct <= 3'd0;
                else if (dbit)  nrztxct <= nrztxct + 3'd1;
                else            nrztxct <= 3'd0;

                if (insth == 4'd6) begin
                    if (nrztxct != 3'd6) begin up <= dbit ? up : ~up; um <= dbit ? ~up : up; end
                    else                 begin up <= ~up; um <= up; nrztxct <= 3'd0; end
                end else begin
                    up <= sb[{1'b1, sadr[1:0]}];
                    um <= sb[sadr[2:0]];
                end
                ug <= 1'b1;
                if (nrztxct != 3'd6) sadr <= sadr - 4'd1;
                if (sadr == 4'd0) begin mbit <= 2'd0; state <= S_OPCODE; end
            end

            // start instruction
            dmid <= dmi;
            if (inst_ready & (state == S_OPCODE) & (inst == 4'b0010)) begin
                bitadr   <= 7'd0;
                nak      <= 1'b1;
                nrzrxct  <= 3'd0;
                crc16_rx <= 16'hFFFF;
            end else if (ug == 1'b0 && dmi != dmid) begin
                timing <= 3'd1;
            end else begin
                timing <= timing + 3'd1;
            end

            // IN instruction: decode NRZI, unstuff zeros, validate CRC16 on SE0
            if (sample) begin
                if (~dmi && ~dpi) begin
                    ukprdy <= 1'b0;
                    if (bitadr > 7'd16) begin
                        if (bitadr >= 7'd32 && crc16_rx == 16'hB001 && !nak) begin
                            packet_valid <= 1'b1;
                        end else begin
                            nak <= 1'b1; // withhold ACK so device retransmits
                        end
                    end
                end else begin
                    if (bitadr == 7'd8) nak <= dmi;
                    if (nrzrxct != 3'd6) begin
                        data[6:0] <= data[7:1];
                        data[7]   <= decoded_bit;
                        bitadr    <= bitadr + 7'd1;
                        nrzon     <= 1'b0;
                        if (bitadr >= 7'd16 && bitadr < 7'd96)
                            crc16_rx <= {1'b0, crc16_rx[15:1]} ^ (crc16_fb ? 16'hA001 : 16'h0000);
                    end else begin
                        nrzon <= 1'b1;
                    end
                    dmis <= dmi;
                    if (decoded_bit) nrzrxct <= nrzrxct + 3'd1;
                    else             nrzrxct <= 3'd0;
                end
            end
            if (ug == 1'b0) begin
                if (bitadr == 7'd24) ukprdy <= 1'b1;
                if (bitadr == 7'd88) ukprdy <= 1'b0;
            end
            if ((bitadr > 7'd11) & (bitadr[2:0] == 3'b000) & (timing == 3'd2)) ukpdat <= data;

            // Timing
            interval <= interval_cy ? 14'd0 : (interval + 14'd1);
            record1  <= record;
            if (~record & record1) bank <= ~bank;

            // Connection status & WDT
            ukprdyd <= ukprdy;
            nakd    <= nak;
            if ((ukprdy && ~ukprdyd) || (inst_ready && state == S_OPCODE && inst == 4'b0010))
                conct <= 24'd0;
            else if (conct[23:22] != 2'b11)
                conct <= conct + 24'd1;
            else begin
                pc    <= 14'd0;
                conct <= 24'd0;
            end
        end
    end

    assign usb_dp_o = up;
    assign usb_dm_o = um;
    assign usb_oe   = ug;
    assign sample   = inst_ready & (state == S_OPCODE) & (inst == 4'b1101) & (timing == 3'd4);
    assign record   = connected & ~nak;
    assign ukpstb   = ~nrzon & ukprdy & (bitadr[2:0] == 3'b100) & (timing == 3'd2);

endmodule
`default_nettype wire
