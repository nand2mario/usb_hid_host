// tb_hub_slow_device.v : A hub with a device that is not ready in time, next to a mouse
//
// Port 1 : FS flash drive. It ACKs its first request, then NAKs for SLOW_MS after every port reset, which is longer
//          than the firmware waits (20 ms with SIM_FAST, 200 ms otherwise).
// Port 2 : FS boot mouse, ready at once. It must work whatever port 1 does.
//
// After giving up on port 1 the firmware has to switch that port off. Otherwise the drive still waits at address 0
// when port 2 is reset, both answer there, the hub garbles the answers, and neither device ever gets an address.
`timescale 1ns/1ps
`include "fw_sim_cfg.vh"

module tb_hub_slow_device #(
    parameter integer SLOW_MS = 25,   // 0 = both devices are ready at once
    parameter integer STOP_MS = 150
);
    reg clk = 0;
    always #10.4166667 clk = ~clk;    // 48 MHz
    reg rst_n = 0;
    initial #1000 rst_n = 1;

    wire host_dp, host_dm, host_oe;
    reg  dev_dp = 1, dev_dm = 0, dev_oe = 0;
    wire bus_dp = host_oe ? host_dp : dev_oe ? dev_dp : 1'b1;
    wire bus_dm = host_oe ? host_dm : dev_oe ? dev_dm : 1'b0;

    wire [3:0] dev_connected;
    wire       mouse_report;

    usb_hid_host #(
        .MINIMAL         (1'b0),
        .BRAM_KB         (`USB_HOST_BRAM_KB),
        .CPU_W           (`USB_HOST_CPU_W),
        .COMPRESSED      (`USB_HOST_COMPRESSED),
        .ENABLE_KBD      (`USB_HOST_ENABLE_KBD),
        .ENABLE_MOUSE    (`USB_HOST_ENABLE_MOUSE),
        .ENABLE_GAMEPAD  (`USB_HOST_ENABLE_GAMEPAD),
        .ENABLE_RUMBLE   (`USB_HOST_ENABLE_RUMBLE),
        .ENABLE_MIDI     (`USB_HOST_ENABLE_MIDI),
        .ENABLE_HUB_PRE  (`USB_HOST_ENABLE_HUB_PRE),
        .ENABLE_UART_DBG (`USB_HOST_ENABLE_UART_DBG),
        .INIT_HEX        (`USB_HOST_INIT_HEX)
    ) u_dut (
        .usbclk (clk), .usbrst_n (rst_n),
        .usb_dp_i (bus_dp), .usb_dm_i (bus_dm), .usb_dp_o (host_dp), .usb_dm_o (host_dm), .usb_oe (host_oe),
        .dev_connected (dev_connected), .mouse_report (mouse_report), .pad_rumble (16'd0)
    );

    // =========================================================================
    // 1. Receiver: host packets, 4 clocks per bit
    // =========================================================================
    reg  [1:0] s0 = 2'b10, s = 2'b10, s_d = 2'b10;
    reg  [7:0] rx [0:79];
    reg  [7:0] sh = 0;
    reg        active = 0, last = 1, got = 0, lv, rb;
    integer    ph = 0, ones = 0, nbit = 0, zeros = 0, rn = 0, se0 = 0, now = 0;

    always @(posedge clk) begin
        now <= now + 1;
        got <= 0;
        s0  <= {bus_dp, bus_dm};
        s   <= s0;
        s_d <= s;
        if (dev_oe) begin
            active = 0; zeros = 0; se0 = 0; ph = 0; last = 1;
        end else begin
            if (s == 2'b00) begin
                se0 = se0 + 1;
                if (active && se0 == 3) begin active = 0; got <= (rn > 0); end
            end else se0 = 0;
            ph = (s != s_d && s != 0 && s_d != 0) ? 0 : (ph + 1) % 4;
            if (ph == 1 && s != 0) begin
                lv = (s == 2'b10); rb = (lv == last); last = lv;
                if (!active) begin
                    if (!rb) zeros = zeros + 1;
                    else begin
                        if (zeros >= 5) begin active = 1; nbit = 0; rn = 0; ones = 1; end
                        zeros = 0;
                    end
                end else if (ones == 6) ones = 0;
                else begin
                    sh = {rb, sh[7:1]}; ones = rb ? ones + 1 : 0; nbit = nbit + 1;
                    if (nbit == 8) begin rx[rn] = sh; rn = rn + 1; nbit = 0; end
                end
            end
        end
    end

    // =========================================================================
    // 2. Transmitter: one answer, or what the host sees when two devices answer at once
    // =========================================================================
    localparam T_IDLE = 0, T_WAIT = 1, T_BITS = 2, T_STUFF = 3, T_SE0 = 4, T_SE0B = 5, T_J = 6, T_OFF = 7;
    reg  [7:0] tx [0:79];
    reg        lvl = 1, clash = 0, tb;
    integer    ts = T_IDLE, tn = 0, tdly = 0, tdiv = 0, tbit = 0, tbyte = 0, tones = 0;

    task drive(input l); begin dev_dp <= l; dev_dm <= ~l; dev_oe <= 1; end endtask

    always @(posedge clk) begin
        if (ts == T_WAIT) begin
            if (tdly != 0) tdly = tdly - 1;
            else begin ts = T_BITS; tbit = 0; tbyte = -1; tdiv = 0; tones = 0; lvl = 1; end
        end else if (ts != T_IDLE) begin
            if (tdiv != 0) tdiv = tdiv - 1;
            else begin
                tdiv = 3;
                case (ts)
                    T_BITS:
                        if (clash) begin              // A few edges, then the line stays put: no valid packet
                            lvl = (tbit < 4) ? ~lvl : 1'b0; drive(lvl);
                            tbit = tbit + 1; if (tbit == 26) ts = T_SE0;
                        end else if (tones == 6) begin lvl = ~lvl; tones = 0; drive(lvl); end
                        else begin
                            tb = (tbyte < 0) ? (tbit == 7) : tx[tbyte][tbit];
                            if (!tb) begin lvl = ~lvl; tones = 0; end else tones = tones + 1;
                            drive(lvl);
                            tbit = tbit + 1;
                            if (tbit == 8) begin
                                tbit = 0; tbyte = tbyte + 1;
                                if (tbyte == tn) ts = (tones == 6) ? T_STUFF : T_SE0;
                            end
                        end
                    T_STUFF: begin lvl = ~lvl; tones = 0; drive(lvl); ts = T_SE0; end
                    T_SE0:   begin dev_dp <= 0; dev_dm <= 0; ts = T_SE0B; end
                    T_SE0B:  ts = T_J;
                    T_J:     begin drive(1'b1); ts = T_OFF; end
                    default: begin dev_oe <= 0; ts = T_IDLE; end
                endcase
            end
        end
    end

    // =========================================================================
    // 3. Hub (0), slow flash drive (1) and mouse (2)
    // =========================================================================
    localparam integer MS = 48000, FAST_MS = 480;    // SIM_FAST turns the firmware's 1 ms delays into 10 us
    reg  [6:0] addr [0:2], new_addr [0:2];
    reg  [7:0] setup [0:7], resp [0:2][0:79];
    integer    rlen [0:2], rpos [0:2], ready_at [0:2], reset_end [0:2];
    reg        dtog [0:2], stall [0:2], enabled [0:2], c_conn [0:2], c_reset [0:2], powered = 0;
    reg  [6:0] ta = 0;
    reg  [3:0] te = 0;
    reg  [7:0] tok = 0;
    reg  [15:0] crc;
    integer    i, k, m, p, wlen, hits, who = 0, clashes = 0, resets = 0;

    task clear(input integer d); begin
        addr[d] = 0; new_addr[d] = 0; rlen[d] = 0; rpos[d] = 0; dtog[d] = 1; stall[d] = 0; ready_at[d] = 0;
    end endtask
    task clear_all; begin
        for (i = 0; i < 3; i = i + 1) begin
            clear(i); enabled[i] = (i == 0); c_conn[i] = 0; c_reset[i] = 0; reset_end[i] = 0;
        end
        powered = 0;
    end endtask
    initial clear_all;

    task put(input integer d, input [7:0] v); begin resp[d][rlen[d]] = v; rlen[d] = rlen[d] + 1; end endtask
    task put4(input integer d, input [31:0] v); begin put(d, v[31:24]); put(d, v[23:16]); put(d, v[15:8]); put(d, v[7:0]); end endtask

    task request(input integer d); begin
        rlen[d] = 0; rpos[d] = 0; dtog[d] = 1; stall[d] = 0;
        wlen = {setup[7], setup[6]}; p = setup[4];
        case ({setup[0], setup[1]})
            16'h8006: case (setup[3])                // GET_DESCRIPTOR
                8'd1: begin
                    put4(d, 32'h12010002); put4(d, (d == 0) ? 32'h09000008 : 32'h00000008);
                    put4(d, (d == 0) ? 32'h24041425 : (d == 1) ? 32'h81073055 : 32'h6D042FC5);
                    put4(d, 32'h00010000); put(d, 0); put(d, 1);
                end
                8'd2: begin                          // One interface: hub, bulk-only storage or boot mouse
                    put4(d, {16'h0902, (d == 0) ? 8'd25 : (d == 1) ? 8'd32 : 8'd34, 8'h00}); put4(d, 32'h01010080); put(d, 50);
                    put4(d, 32'h09040000);
                    if (d == 0)      begin put4(d, 32'h01090000); put(d, 0); put4(d, 32'h07058103); put4(d, 32'h01000CFF); rlen[d] = rlen[d] - 1; end
                    else if (d == 1) begin put4(d, 32'h02080650); put(d, 0); put4(d, 32'h07058102); put(d, 64); put(d, 0); put(d, 0);
                                           put4(d, 32'h07050202); put(d, 64); put(d, 0); put(d, 0); end
                    else             begin put4(d, 32'h01030102); put(d, 0); put4(d, 32'h09211101); put4(d, 32'h00012234); put(d, 0);
                                           put4(d, 32'h07058103); put(d, 8); put(d, 0); put(d, 1); end
                end
                default: stall[d] = 1;
            endcase
            16'h8106: stall[d] = 1;                  // No report descriptor: the boot protocol is enough
            16'h0005: new_addr[d] = setup[2][6:0];
            16'hA006: begin put4(d, 32'h09290200); put4(d, 32'h00320100); put(d, 8'hFF); end
            16'hA300: if (p > 2) put4(d, 32'h00010000);  // Port status: 3 and 4 are empty
            else begin
                put(d, {3'd0, (now < reset_end[p]), 2'd0, enabled[p], powered}); put(d, {7'd0, powered});
                put(d, {7'd0, c_conn[p]}); put(d, {3'd0, c_reset[p], 4'd0});
            end
            16'h2303:
                if (setup[2] == 8 && !powered && p == 2) begin powered = 1; c_conn[1] = 1; c_conn[2] = 1; end
                else if (setup[2] == 4) begin enabled[p] = 0; clear(p); reset_end[p] = now + 15*FAST_MS; if (p == 1) resets = resets + 1; end
            16'h2301:
                if (setup[2] == 16) c_conn[p] = 0; else if (setup[2] == 20) c_reset[p] = 0; else if (setup[2] == 1) enabled[p] = 0;
            default: ;
        endcase
        if (rlen[d] > wlen) rlen[d] = wlen;
    end endtask

    task answer(input integer len); begin tn = len; tdly = 16; clash = 0; ts = T_WAIT; end endtask
    task answer_clash;             begin clash = 1; tdly = 16; ts = T_WAIT; clashes = clashes + 1; end endtask

    always @(posedge clk) begin
        for (i = 1; i < 3; i = i + 1)
            if (reset_end[i] != 0 && now == reset_end[i]) begin
                enabled[i] = 1; c_reset[i] = 1; clear(i);
                ready_at[i] = (i == 1) ? now + SLOW_MS*MS : 0;
            end
        if (se0 >= 480) clear_all;                   // Bus reset

        if (got) begin
            if (rn == 3 && (rx[0] == 8'h69 || rx[0] == 8'hE1 || rx[0] == 8'h2D)) begin
                tok = rx[0]; ta = rx[1][6:0]; te = {rx[2][2:0], rx[1][7]};
                hits = 0;
                for (i = 0; i < 3; i = i + 1) if (addr[i] == ta && enabled[i]) begin hits = hits + 1; who = i; end
                if (tok == 8'h69 && hits > 1) answer_clash;
                else if (tok == 8'h69 && hits == 1) begin
                    if (te != 0 && who == 2) begin   // The mouse moves
                        rlen[2] = 0; rpos[2] = 0; put4(2, 32'h00050300);
                    end
                    if (stall[who])                begin tx[0] = 8'h1E; answer(1); end
                    else if (now < ready_at[who] || (te != 0 && who != 2)) begin tx[0] = 8'h5A; answer(1); end
                    else begin
                        m = rlen[who] - rpos[who]; if (m > 8) m = 8;
                        tx[0] = dtog[who] ? 8'h4B : 8'hC3; crc = 16'hFFFF;
                        for (k = 0; k < m; k = k + 1) begin
                            tx[1+k] = resp[who][rpos[who]+k]; crc = crc ^ {8'd0, tx[1+k]};
                            repeat (8) crc = crc[0] ? ((crc >> 1) ^ 16'hA001) : (crc >> 1);
                        end
                        tx[1+m] = ~crc[7:0]; tx[2+m] = ~crc[15:8]; answer(m + 3);
                        tok = 8'h70;                 // Waiting for the host's ACK
                    end
                end
            end else if ((rx[0] == 8'hC3 || rx[0] == 8'h4B) && (tok == 8'h2D || tok == 8'hE1)) begin
                hits = 0;
                if (tok == 8'h2D) for (k = 0; k < 8; k = k + 1) setup[k] = rx[1+k];
                for (m = 0; m < 3; m = m + 1) if (addr[m] == ta && enabled[m]) begin
                    hits = hits + 1;
                    if (tok == 8'h2D) request(m);
                end
                if (hits > 1) answer_clash; else if (hits == 1) begin tx[0] = 8'hD2; answer(1); end
                tok = 0;
            end else if (rx[0] == 8'hD2 && tok == 8'h70) begin
                m = rlen[who] - rpos[who]; rpos[who] = rpos[who] + ((m > 8) ? 8 : m); dtog[who] = ~dtog[who];
                if (te == 0 && new_addr[who] != 0) begin addr[who] = new_addr[who]; new_addr[who] = 0; end
                tok = 0;
            end
        end
    end

    // =========================================================================
    // 4. Result
    // =========================================================================
    always @(posedge clk) if (mouse_report) begin
        $display("PASS [hub, slow device %0d ms]: the mouse works, conn=%b clashes=%0d tries at port 1=%0d (%0d ms)",
                 SLOW_MS, dev_connected, clashes, resets, now/MS);
        $finish(0);
    end
    initial begin
        #(STOP_MS*1_000_000.0);
        $display("FAIL [hub, slow device %0d ms]: no mouse, conn=%b clashes at address 0=%0d", SLOW_MS, dev_connected, clashes);
        $fatal(1);
    end
endmodule
