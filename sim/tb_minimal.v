// tb_minimal.v : Verify MINIMAL=1 (original UKP 12 MHz engine) in both usb_hid_host and usb_hid_host_v1
// Instantiates a behavioral Low-Speed USB Keyboard responder (using sim/usb_phy_gpio @ 48 MHz)
// while DUTs run on 12 MHz usbclk.
`timescale 1ns/1ps

module tb_minimal;
    // 48 MHz clock for behavioral LS device PHY; exact /4 = 12 MHz for UKP DUT
    reg clk48 = 1'b0;
    always #10.4166667 clk48 = ~clk48;

    reg [1:0] div4 = 2'd0;
    always @(posedge clk48) div4 <= div4 + 2'd1;
    wire clk12 = div4[1];

    reg rst_n = 1'b0;

    // -------------------------------------------------------------------------
    // DUT 1: usb_hid_host #(.MINIMAL(1'b1)) (v2 unified ports)
    // -------------------------------------------------------------------------
    wire h_dp_o, h_dm_o, h_oe;
    wire d_dp_o, d_dm_o, d_oe;
    wire bus_dp = h_oe ? h_dp_o : (d_oe ? d_dp_o : 1'b0); // LS idle: D-=1, D+=0
    wire bus_dm = h_oe ? h_dm_o : (d_oe ? d_dm_o : 1'b1);

    wire [3:0] dev_connected;
    wire [2:0] dev_type;
    wire       root_attached, conerr, kbd_report;
    wire [7:0] kbd_modifiers, kbd_key1, kbd_key2, kbd_key3, kbd_key4;

    usb_hid_host #(
        .MINIMAL     (1'b1),
        .MIN_ROM_HEX ("rtl/usb_hid_host_min_rom.hex")
    ) u_dut_v2 (
        .usbclk        (clk12),
        .usbrst_n      (rst_n),
        .usb_dp_i      (bus_dp),
        .usb_dm_i      (bus_dm),
        .usb_dp_o      (h_dp_o),
        .usb_dm_o      (h_dm_o),
        .usb_oe        (h_oe),
        .dev_connected (dev_connected),
        .dev_type      (dev_type),
        .dev_idx       (),
        .root_attached (root_attached),
        .dev_fs        (),
        .conerr        (conerr),
        .kbd_report    (kbd_report),
        .kbd_modifiers (kbd_modifiers),
        .kbd_key1      (kbd_key1),
        .kbd_key2      (kbd_key2),
        .kbd_key3      (kbd_key3),
        .kbd_key4      (kbd_key4),
        .kbd_key5      (),
        .kbd_key6      (),
        .mouse_report  (),
        .mouse_btn     (),
        .mouse_dx      (),
        .mouse_dy      (),
        .mouse_wheel   (),
        .pad_report    (),
        .pad_dpad      (),
        .pad_btns      (),
        .pad_lx        (),
        .pad_ly        (),
        .pad_rx        (),
        .pad_ry        (),
        .pad_lt        (),
        .pad_rt        (),
        .pad_rumble    (16'd0),
        .midi_valid    (),
        .midi_pkt      (),
        .dbg_uart_tx   ()
    );

    // -------------------------------------------------------------------------
    // DUT 2 (compile + parallel lockstep check): usb_hid_host_v1 #(.MINIMAL(1'b1))
    // -------------------------------------------------------------------------
    wire v1_dp = bus_dp;
    wire v1_dm = bus_dm;
    // Note: instantiate usb_hid_host_v1 on its own isolated inout wires driven by bus_dp/dm
    // via a separate identical responder or just verify it receives the same RX stream:
    // Here we check usb_hid_host_v1 with its own separate LS keyboard bus!
    wire v1_bus_dp, v1_bus_dm;
    wire d2_dp_o, d2_dm_o, d2_oe;
    wire [1:0] v1_typ;
    wire       v1_report, v1_conerr;
    wire [7:0] v1_kmod, v1_k1;

    assign (weak0, weak1) v1_bus_dp = d2_oe ? d2_dp_o : 1'b0;
    assign (weak0, weak1) v1_bus_dm = d2_oe ? d2_dm_o : 1'b1;

    usb_hid_host_v1 #(
        .MINIMAL     (1'b1),
        .MIN_ROM_HEX ("rtl/usb_hid_host_min_rom.hex")
    ) u_dut_v1 (
        .usbclk         (clk12),
        .usbrst_n       (rst_n),
        .usb_dm         (v1_bus_dm),
        .usb_dp         (v1_bus_dp),
        .typ            (v1_typ),
        .report         (v1_report),
        .conerr         (v1_conerr),
        .key_modifiers  (v1_kmod),
        .key1           (v1_k1),
        .key2           (),
        .key3           (),
        .key4           (),
        .mouse_btn      (),
        .mouse_dx       (),
        .mouse_dy       (),
        .game_l         (),
        .game_r         (),
        .game_u         (),
        .game_d         (),
        .game_a         (),
        .game_b         (),
        .game_x         (),
        .game_y         (),
        .game_sel       (),
        .game_sta       (),
        .dbg_hid_report ()
    );

    // Shared helper module: Behavioral LS Boot Keyboard responder
    // u_dev1: Boot device (NAKs 1st SET_PROTOCOL status IN, injects 1 bad-CRC EP1 report -> verifies no ACK & no corrupted report)
    // u_dev2: Non-boot device (STALLs SET_PROTOCOL status IN — must NOT hang!)
    wire dev1_sp_seen, dev1_bad_crc_rejected, dev2_sp_stalled;
    ls_kbd_dev #(.STALL_SET_PROTO(1'b0), .INJECT_BAD_CRC(1'b1)) u_dev1 (
        .clk48(clk48), .rst_n(rst_n),
        .bus_dp(bus_dp), .bus_dm(bus_dm),
        .dev_dp_o(d_dp_o), .dev_dm_o(d_dm_o), .dev_oe(d_oe),
        .set_proto_seen(dev1_sp_seen), .set_proto_stalled(),
        .bad_crc_rejected(dev1_bad_crc_rejected)
    );

    ls_kbd_dev #(.STALL_SET_PROTO(1'b1), .INJECT_BAD_CRC(1'b0)) u_dev2 (
        .clk48(clk48), .rst_n(rst_n),
        .bus_dp(v1_bus_dp), .bus_dm(v1_bus_dm),
        .dev_dp_o(d2_dp_o), .dev_dm_o(d2_dm_o), .dev_oe(d2_oe),
        .set_proto_seen(), .set_proto_stalled(dev2_sp_stalled),
        .bad_crc_rejected()
    );

    integer cyc;
    reg v2_ok = 1'b0;
    reg v1_ok = 1'b0;
    reg bad_report_seen = 1'b0;

    always @(posedge clk12) begin
        if (kbd_report) begin
            if (kbd_modifiers == 8'h02 && kbd_key1 == 8'h04 && dev_type == 3'd1)
                v2_ok <= 1'b1;
            else
                bad_report_seen <= 1'b1; // corrupted or spurious report!
        end
        if (v1_report && v1_typ == 2'd1 && v1_kmod == 8'h02 && v1_k1 == 8'h04)
            v1_ok <= 1'b1;
    end

    initial begin
        rst_n = 1'b0;
        repeat (40) @(posedge clk12);
        rst_n = 1'b1;

        for (cyc = 0; cyc < 150000; cyc = cyc + 1) begin
            @(posedge clk12);
            if (bad_report_seen) begin
                $display("FAIL [MINIMAL=1]: spurious or bad-CRC kbd_report! mod=%02x k1=%02x conn=%b",
                         kbd_modifiers, kbd_key1, dev_connected);
                $fatal(1);
            end
            if (v2_ok && v1_ok && dev1_sp_seen && dev1_bad_crc_rejected && dev2_sp_stalled) begin
                $display("PASS [MINIMAL=1 UKP 12MHz]: usb_hid_host(SetProto+CRC16)=OK usb_hid_host_v1(SetProtoSTALL)=OK mod=%02x key1=%02x (12MHz cyc=%0d)",
                         kbd_modifiers, kbd_key1, cyc);
                $finish;
            end
        end

        $display("FAIL [MINIMAL=1]: timeout v2_ok=%b(sp=%b crc=%b conn=%b typ=%0d mod=%02x k1=%02x pc=%h st=%0d) v1_ok=%b(stall=%b typ=%0d mod=%02x k1=%02x pc=%h)",
                 v2_ok, dev1_sp_seen, dev1_bad_crc_rejected, dev_connected, dev_type, kbd_modifiers, kbd_key1,
                 u_dut_v2.gen_minimal.u_min.u_ukp.pc, u_dut_v2.gen_minimal.u_min.u_ukp.state,
                 v1_ok, dev2_sp_stalled, v1_typ, v1_kmod, v1_k1,
                 u_dut_v1.gen_v1_min.u_min.u_ukp.pc);
        $fatal(1);
    end
endmodule

// Simple Low-Speed Boot Keyboard behavioral responder for UKP enumeration + interrupt IN
module ls_kbd_dev #(
    parameter [0:0] STALL_SET_PROTO = 1'b0,
    parameter [0:0] INJECT_BAD_CRC  = 1'b0
) (
    input  wire clk48,
    input  wire rst_n,
    input  wire bus_dp,
    input  wire bus_dm,
    output wire dev_dp_o,
    output wire dev_dm_o,
    output wire dev_oe,
    output reg  set_proto_seen    = 1'b0,
    output reg  set_proto_stalled = 1'b0,
    output reg  bad_crc_rejected  = 1'b0
);
    reg        tx_start = 1'b0, tx_valid = 1'b0;
    reg  [7:0] tx_data  = 8'd0;
    wire       tx_ready, tx_busy;
    wire       rx_active, rx_valid, rx_eop, rx_err;
    wire [7:0] rx_data;

    usb_phy_gpio u_phy (
        .clk(clk48), .rst_n(rst_n),
        .usb_dp_i(bus_dp), .usb_dm_i(bus_dm),
        .usb_dp_o(dev_dp_o), .usb_dm_o(dev_dm_o), .usb_oe(dev_oe),
        .cfg_fs(1'b0), .cfg_pol_fs(1'b0), .bus_reset(1'b0),
        .line_state(),
        .tx_start(tx_start), .tx_keepalive(1'b0), .tx_no_eop(1'b0),
        .tx_valid(tx_valid), .tx_data(tx_data), .tx_ready(tx_ready), .tx_busy(tx_busy),
        .tx_bit_valid(), .tx_bit_val(),
        .rx_active(rx_active), .rx_bit_valid(), .rx_bit_val(),
        .rx_valid(rx_valid), .rx_data(rx_data), .rx_eop(rx_eop), .rx_err(rx_err)
    );

    function [15:0] crc16_b;
        input [15:0] c_in;
        input [7:0]  d_in;
        reg [15:0] c;
        integer i;
        begin
            c = c_in;
            for (i = 0; i < 8; i = i + 1)
                c = {1'b0, c[15:1]} ^ ((c[0] ^ d_in[i]) ? 16'hA001 : 16'h0000);
            crc16_b = c;
        end
    endfunction

    reg [7:0] rx_buf [0:31];
    integer   rx_len = 0;
    reg [7:0] tx_buf [0:31];
    reg       pend_tx = 1'b0;
    integer   pend_len = 0;

    reg [7:0] last_tok = 8'd0;
    reg [3:0] last_ep  = 4'd0;
    reg [7:0] req_bmReq = 8'd0;
    reg [7:0] req_bReq = 8'd0;
    reg [7:0] req_desc = 8'd0;
    reg       ep0_tog  = 1'b1;
    reg       ep1_tog  = 1'b0;
    integer   ep0_off  = 0;
    integer   sp_naks  = 0;
    reg       bad_crc_sent = 1'b0;
    reg       expect_no_ack = 1'b0;

    // 18B Device Descriptor + 18B Config/Interface Descriptor (Class=3, Sub=1, Proto=1)
    reg [7:0] dev_desc [0:17];
    reg [7:0] cfg_desc [0:33];
    initial begin
        dev_desc[0]=18; dev_desc[1]=1; dev_desc[2]=8'h10; dev_desc[3]=8'h01;
        dev_desc[4]=0;  dev_desc[5]=0; dev_desc[6]=0;     dev_desc[7]=8;
        dev_desc[8]=8'h34; dev_desc[9]=8'h12; dev_desc[10]=8'h78; dev_desc[11]=8'h56;
        dev_desc[12]=0; dev_desc[13]=1; dev_desc[14]=0; dev_desc[15]=0; dev_desc[16]=0; dev_desc[17]=1;

        // Config (9B)
        cfg_desc[0]=9; cfg_desc[1]=2; cfg_desc[2]=34; cfg_desc[3]=0;
        cfg_desc[4]=1; cfg_desc[5]=1; cfg_desc[6]=0; cfg_desc[7]=8'hA0; cfg_desc[8]=50;
        // Interface (9B): Class=3 (HID), Sub=1 (Boot), Proto=1 (Keyboard)
        cfg_desc[9]=9; cfg_desc[10]=4; cfg_desc[11]=0; cfg_desc[12]=0; cfg_desc[13]=1;
        cfg_desc[14]=3; cfg_desc[15]=1; cfg_desc[16]=1; cfg_desc[17]=0;
        // HID (9B)
        cfg_desc[18]=9; cfg_desc[19]=8'h21; cfg_desc[20]=8'h11; cfg_desc[21]=8'h01;
        cfg_desc[22]=0; cfg_desc[23]=1; cfg_desc[24]=8'h22; cfg_desc[25]=63; cfg_desc[26]=0;
        // EP1 IN (7B)
        cfg_desc[27]=7; cfg_desc[28]=5; cfg_desc[29]=8'h81; cfg_desc[30]=3;
        cfg_desc[31]=8; cfg_desc[32]=0; cfg_desc[33]=10;
    end

    task prep_data;
        input [7:0] pid;
        input integer n;
        reg [15:0] c;
        integer k;
        begin
            tx_buf[0] = pid;
            c = 16'hFFFF;
            for (k = 0; k < n; k = k + 1) c = crc16_b(c, tx_buf[1 + k]);
            c = ~c;
            tx_buf[1 + n] = c[7:0];
            tx_buf[2 + n] = c[15:8];
            pend_len = n + 3;
            pend_tx  = 1'b1;
        end
    endtask

    always @(posedge clk48) begin
        if (rx_valid) begin
            rx_buf[rx_len] <= rx_data;
            rx_len <= rx_len + 1;
        end
        if (rx_eop) begin : on_eop
            integer k, n;
            if (rx_len >= 1) begin
                case (rx_buf[0])
                    8'h2D, 8'h69, 8'hE1: begin
                        last_tok = rx_buf[0];
                        last_ep  = {rx_buf[2][2:0], rx_buf[1][7]};
                        if (rx_buf[0] == 8'h69) begin
                            if (last_ep == 4'd0) begin
                                if (req_bReq == 8'h06 && req_desc == 8'h01) begin
                                    n = (18 - ep0_off > 8) ? 8 : (18 - ep0_off);
                                    if (n < 0) n = 0;
                                    for (k = 0; k < n; k = k + 1) tx_buf[1 + k] = dev_desc[ep0_off + k];
                                    prep_data(ep0_tog ? 8'h4B : 8'hC3, n);
                                    ep0_off = ep0_off + n;
                                    ep0_tog = ~ep0_tog;
                                end else if (req_bReq == 8'h06 && req_desc == 8'h02) begin
                                    n = (34 - ep0_off > 8) ? 8 : (34 - ep0_off);
                                    if (n < 0) n = 0;
                                    for (k = 0; k < n; k = k + 1) tx_buf[1 + k] = cfg_desc[ep0_off + k];
                                    prep_data(ep0_tog ? 8'h4B : 8'hC3, n);
                                    ep0_off = ep0_off + n;
                                    ep0_tog = ~ep0_tog;
                                end else if (req_bmReq == 8'h21 && req_bReq == 8'h0B) begin
                                    // HID SET_PROTOCOL(0) status stage
                                    if (STALL_SET_PROTO) begin
                                        set_proto_stalled <= 1'b1;
                                        tx_buf[0] = 8'h1E; // STALL!
                                        pend_len  = 1;
                                        pend_tx   = 1'b1;
                                    end else if (sp_naks == 0) begin
                                        sp_naks   = 1;
                                        tx_buf[0] = 8'h5A; // NAK 1st attempt to test retry
                                        pend_len  = 1;
                                        pend_tx   = 1'b1;
                                    end else begin
                                        prep_data(8'h4B, 0); // DATA1 ZLP status OK
                                    end
                                end else begin
                                    prep_data(8'h4B, 0);
                                end
                            end else begin
                                if (INJECT_BAD_CRC && !bad_crc_sent) begin
                                    // Corrupt 1st EP1 report (garbage payload + flipped CRC16): host must reject & NOT ACK!
                                    bad_crc_sent  = 1'b1;
                                    expect_no_ack = 1'b1;
                                    tx_buf[1] = 8'hFF; tx_buf[2] = 8'h00; tx_buf[3] = 8'h55; tx_buf[4] = 8'h00;
                                    tx_buf[5] = 8'h00; tx_buf[6] = 8'h00; tx_buf[7] = 8'h00; tx_buf[8] = 8'h00;
                                    prep_data(ep1_tog ? 8'h4B : 8'hC3, 8);
                                    tx_buf[9] = tx_buf[9] ^ 8'h01; // corrupt CRC16!
                                end else begin
                                    if (expect_no_ack) begin
                                        // Host retried IN without sending ACK for the bad-CRC packet!
                                        bad_crc_rejected <= 1'b1;
                                        expect_no_ack     = 1'b0;
                                    end
                                    // EP1 IN Boot Keyboard report: LShift (0x02) + 'a' (0x04)
                                    tx_buf[1] = 8'h02; tx_buf[2] = 8'h00; tx_buf[3] = 8'h04; tx_buf[4] = 8'h00;
                                    tx_buf[5] = 8'h00; tx_buf[6] = 8'h00; tx_buf[7] = 8'h00; tx_buf[8] = 8'h00;
                                    prep_data(ep1_tog ? 8'h4B : 8'hC3, 8);
                                    ep1_tog = ~ep1_tog;
                                end
                            end
                        end
                    end
                    8'hD2: begin
                        if (expect_no_ack) begin
                            $display("FAIL [MINIMAL=1]: host sent ACK for a bad-CRC packet!");
                            $fatal(1);
                        end
                    end
                    8'hC3, 8'h4B: begin
                        if (last_tok == 8'h2D && rx_len >= 11) begin
                            req_bmReq = rx_buf[1];
                            req_bReq  = rx_buf[2];
                            req_desc  = rx_buf[4];
                            ep0_off   = 0;
                            ep0_tog   = 1'b1;
                            if (rx_buf[1] == 8'h21 && rx_buf[2] == 8'h0B &&
                                rx_buf[3] == 8'h00 && rx_buf[4] == 8'h00 &&
                                rx_buf[5] == 8'h00 && rx_buf[6] == 8'h00 &&
                                rx_buf[9] == 8'hC6 && rx_buf[10] == 8'hE0)
                                set_proto_seen <= 1'b1;
                        end
                        tx_buf[0] = 8'hD2; // ACK
                        pend_len  = 1;
                        pend_tx   = 1'b1;
                    end
                    default: ;
                endcase
            end
            rx_len <= 0;
        end
    end

    always begin
        @(posedge clk48);
        if (pend_tx) begin : do_tx
            integer j;
            pend_tx = 1'b0;
            repeat (160) @(posedge clk48);
            tx_data  <= tx_buf[0];
            tx_valid <= 1'b1;
            tx_start <= 1'b1;
            @(posedge clk48);
            tx_start <= 1'b0;
            for (j = 0; j < pend_len; j = j + 1) begin
                while (!tx_ready) @(posedge clk48);
                if (j + 1 < pend_len) begin
                    tx_data  <= tx_buf[j + 1];
                    tx_valid <= 1'b1;
                end else begin
                    tx_valid <= 1'b0;
                end
                @(posedge clk48);
            end
            while (tx_busy) @(posedge clk48);
        end
    end
endmodule
