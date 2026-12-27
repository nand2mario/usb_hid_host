// tb_phy_sie.v : Unit testbench for serv_8bit_bram + usb_sie_host (bit-serial CRC5/16 + zero-copy DMA) + usb_phy_gpio
`timescale 1ns/1ps

module tb_phy_sie;
    reg clk = 0;
    always #10.4166667 clk = ~clk; // 48 MHz

    reg rst_n = 0;

    // CPU-side dbus to serv_8bit_bram (tests both BRAM 32b->8b bridge and SIE MMIO)
    reg [31:0] dbus_adr = 0;
    reg [31:0] dbus_dat = 0;
    reg [3:0]  dbus_sel = 4'hF;
    reg        dbus_we  = 0;
    reg        dbus_cyc = 0;
    wire [31:0] dbus_rdt;
    wire        dbus_ack;

    wire        dma_req, dma_we, dma_ack;
    wire [12:0] dma_addr;
    wire [7:0]  dma_wdata, dma_rdata;

    wire        mmio_sel, mmio_we;
    wire [31:0] mmio_addr, mmio_wdata, sie_rdata;

    serv_8bit_bram #(
        .BRAM_KB (8),
        .ADDR_W  (13)
    ) u_bram (
        .clk        (clk),
        .rst_n      (rst_n),
        .ibus_adr   (32'd0),
        .ibus_cyc   (1'b0),
        .ibus_rdt   (),
        .ibus_ack   (),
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
        .mmio_rdata (sie_rdata)
    );

    // Fused Host SIE + PHY
    wire       host_dp_o, host_dm_o, host_oe;
    wire       dev_attached, dev_fs;

    // Device PHY
    reg        dev_present = 0;
    reg        dev_is_fs   = 1;
    wire       dev_dp_o, dev_dm_o, dev_oe;
    reg        dev_tx_start = 0, dev_tx_valid = 0;
    reg [7:0]  dev_tx_data  = 0;
    wire       dev_tx_ready, dev_tx_busy;
    wire       dev_rx_active, dev_rx_valid, dev_rx_eop, dev_rx_err;
    wire [7:0] dev_rx_data;

    wire bus_dp = host_oe ? host_dp_o : (dev_oe ? dev_dp_o : (dev_present ? (dev_is_fs ? 1'b1 : 1'b0) : 1'b0));
    wire bus_dm = host_oe ? host_dm_o : (dev_oe ? dev_dm_o : (dev_present ? (dev_is_fs ? 1'b0 : 1'b1) : 1'b0));

    usb_sie_phy #(.ADDR_W(13), .ENABLE_HUB_PRE(1'b1)) u_host (
        .clk(clk), .rst_n(rst_n),
        .usb_dp_i(bus_dp), .usb_dm_i(bus_dm),
        .usb_dp_o(host_dp_o), .usb_dm_o(host_dm_o), .usb_oe(host_oe),
        .reg_sel(mmio_sel && (mmio_addr[31:28] == 4'h1)),
        .reg_we(mmio_we),
        .reg_addr(mmio_addr[3:2]),
        .reg_wdata(mmio_wdata),
        .reg_rdata(sie_rdata),
        .dma_req(dma_req), .dma_we(dma_we), .dma_addr(dma_addr),
        .dma_wdata(dma_wdata), .dma_rdata(dma_rdata), .dma_ack(dma_ack),
        .dev_attached(dev_attached), .dev_fs(dev_fs)
    );

    usb_phy_gpio u_dev_phy (
        .clk(clk), .rst_n(rst_n),
        .usb_dp_i(bus_dp), .usb_dm_i(bus_dm),
        .usb_dp_o(dev_dp_o), .usb_dm_o(dev_dm_o), .usb_oe(dev_oe),
        .cfg_fs(dev_is_fs), .cfg_pol_fs(dev_is_fs), .bus_reset(1'b0),
        .line_state(),
        .tx_start(dev_tx_start), .tx_keepalive(1'b0), .tx_no_eop(1'b0),
        .tx_valid(dev_tx_valid), .tx_data(dev_tx_data), .tx_ready(dev_tx_ready), .tx_busy(dev_tx_busy),
        .tx_bit_valid(), .tx_bit_val(),
        .rx_active(dev_rx_active), .rx_bit_valid(), .rx_bit_val(),
        .rx_valid(dev_rx_valid), .rx_data(dev_rx_data), .rx_eop(dev_rx_eop), .rx_err(dev_rx_err)
    );

    // Reference CRC5 & CRC16
    function [4:0] ref_crc5;
        input [10:0] d;
        reg [4:0] c;
        integer i;
        reg fb;
        begin
            c = 5'b11111;
            for (i = 0; i < 11; i = i + 1) begin
                fb = c[4] ^ d[i];
                c  = {c[3:0], 1'b0} ^ (fb ? 5'b00101 : 5'b00000);
            end
            ref_crc5 = {~c[0], ~c[1], ~c[2], ~c[3], ~c[4]};
        end
    endfunction

    function [15:0] ref_crc16_byte;
        input [15:0] c_in;
        input [7:0]  d_in;
        reg [15:0] c;
        integer i;
        reg fb;
        begin
            c = c_in;
            for (i = 0; i < 8; i = i + 1) begin
                fb = c[0] ^ d_in[i];
                c  = {1'b0, c[15:1]} ^ (fb ? 16'hA001 : 16'h0000);
            end
            ref_crc16_byte = c;
        end
    endfunction

    // Behavioral USB device responder
    reg [7:0] dev_rx_buf [0:127];
    integer   dev_rx_len = 0;
    reg [7:0] dev_tx_buf [0:127];
    integer   dev_tx_len = 0;
    integer   dev_tx_idx = 0;

    reg [2:0] resp_mode = 3'd0; // 0=silent, 1=ACK, 2=DATA, 3=NAK, 4=STALL, 5=BAD_CRC
    reg [7:0] resp_data_pid = 8'h4B;
    integer   resp_data_len = 0;
    reg [7:0] resp_payload [0:63];
    integer   sof_rx_cnt = 0;
    integer   ack_rx_cnt = 0;
    reg [7:0] last_tok_pid = 0;
    reg [7:0] last_tok_b0 = 0, last_tok_b1 = 0;
    reg       crc5_ok_all = 1'b1;
    reg       data_crc16_ok = 1'b1;

    task dev_send_packet;
        input integer len;
        integer j;
        begin
            repeat (dev_is_fs ? 12 : 96) @(posedge clk);
            dev_tx_len <= len;
            dev_tx_idx <= 0;
            dev_tx_data  <= dev_tx_buf[0];
            dev_tx_valid <= 1'b1;
            dev_tx_start <= 1'b1;
            @(posedge clk);
            dev_tx_start <= 1'b0;
            for (j = 0; j < len; j = j + 1) begin
                while (!dev_tx_ready) @(posedge clk);
                if (j + 1 < len) begin
                    dev_tx_data  <= dev_tx_buf[j + 1];
                    dev_tx_valid <= 1'b1;
                end else begin
                    dev_tx_valid <= 1'b0;
                end
                @(posedge clk);
            end
            while (dev_tx_busy) @(posedge clk);
        end
    endtask

    always @(posedge clk) begin
        if (dev_rx_valid) begin
            dev_rx_buf[dev_rx_len] <= dev_rx_data;
            dev_rx_len <= dev_rx_len + 1;
        end
        if (dev_rx_eop) begin : on_dev_eop
            integer k;
            reg [15:0] c;
            reg [4:0]  exp_c5;
            if (dev_rx_len >= 1) begin
                if (dev_rx_buf[0] == 8'hA5 && dev_rx_len == 3) begin
                    exp_c5 = ref_crc5({dev_rx_buf[2][2:0], dev_rx_buf[1]});
                    if (dev_rx_buf[2][7:3] != exp_c5) crc5_ok_all = 1'b0;
                    sof_rx_cnt = sof_rx_cnt + 1;
                end else if (dev_rx_buf[0] == 8'hD2) begin
                    ack_rx_cnt = ack_rx_cnt + 1;
                end else if (dev_rx_buf[0] == 8'h2D || dev_rx_buf[0] == 8'hE1 || dev_rx_buf[0] == 8'h69) begin
                    last_tok_pid = dev_rx_buf[0];
                    last_tok_b0  = dev_rx_buf[1];
                    last_tok_b1  = dev_rx_buf[2];
                    exp_c5 = ref_crc5({dev_rx_buf[2][2:0], dev_rx_buf[1]});
                    if (dev_rx_buf[2][7:3] != exp_c5) crc5_ok_all = 1'b0;
                    if (dev_rx_buf[0] == 8'h69) begin
                        if (resp_mode == 3'd2 || resp_mode == 3'd5) begin
                            dev_tx_buf[0] = resp_data_pid;
                            c = 16'hFFFF;
                            for (k = 0; k < resp_data_len; k = k + 1) begin
                                dev_tx_buf[1 + k] = resp_payload[k];
                                c = ref_crc16_byte(c, resp_payload[k]);
                            end
                            dev_tx_buf[1 + resp_data_len]     = (resp_mode == 3'd5) ? (~c[7:0] ^ 8'hFF) : ~c[7:0];
                            dev_tx_buf[1 + resp_data_len + 1] = ~c[15:8];
                            dev_send_packet(resp_data_len + 3);
                        end else if (resp_mode == 3'd3) begin
                            dev_tx_buf[0] = 8'h5A; dev_send_packet(1);
                        end else if (resp_mode == 3'd4) begin
                            dev_tx_buf[0] = 8'h1E; dev_send_packet(1);
                        end
                    end
                end else if (dev_rx_buf[0] == 8'hC3 || dev_rx_buf[0] == 8'h4B) begin
                    // Verify received DATA0/DATA1 CRC16!
                    c = 16'hFFFF;
                    for (k = 1; k < dev_rx_len; k = k + 1)
                        c = ref_crc16_byte(c, dev_rx_buf[k]);
                    if (c != 16'hB001) data_crc16_ok = 1'b0;

                    if (resp_mode == 3'd1) begin
                        dev_tx_buf[0] = 8'hD2; dev_send_packet(1);
                    end else if (resp_mode == 3'd3) begin
                        dev_tx_buf[0] = 8'h5A; dev_send_packet(1);
                    end else if (resp_mode == 3'd4) begin
                        dev_tx_buf[0] = 8'h1E; dev_send_packet(1);
                    end
                end
            end
            dev_rx_len <= 0;
        end
    end

    // CPU dbus helpers
    task bus_wr;
        input [31:0] addr;
        input [31:0] val;
        input [3:0]  sel;
        begin
            @(posedge clk);
            dbus_adr <= addr;
            dbus_dat <= val;
            dbus_sel <= sel;
            dbus_we  <= 1'b1;
            dbus_cyc <= 1'b1;
            @(posedge clk);
            while (!dbus_ack) @(posedge clk);
            dbus_cyc <= 1'b0;
            dbus_we  <= 1'b0;
        end
    endtask

    task bus_rd;
        input  [31:0] addr;
        output [31:0] val;
        begin
            @(posedge clk);
            dbus_adr <= addr;
            dbus_sel <= 4'hF;
            dbus_we  <= 1'b0;
            dbus_cyc <= 1'b1;
            @(posedge clk);
            while (!dbus_ack) @(posedge clk);
            val = dbus_rdt;
            dbus_cyc <= 1'b0;
        end
    endtask

    task wait_xfer_done;
        output [31:0] st;
        integer guard;
        begin
            guard = 0;
            st = 32'd1;
            while (st[0] && guard < 20000) begin
                bus_rd(32'h1000_0000, st);
                guard = guard + 1;
            end
            if (guard >= 20000) begin
                $display("FAIL: wait_xfer_done timeout!");
                $finish(1);
            end
        end
    endtask

    // Helper: write 3-byte Token (+ optional DATA_PID) into BRAM word at base_addr
    task write_tok;
        input [31:0] base_addr;
        input [7:0]  pid;
        input [6:0]  uaddr;
        input [3:0]  endp;
        input [7:0]  dpid;
        reg [10:0] d11;
        reg [4:0]  c5;
        begin
            d11 = {endp, uaddr};
            c5  = ref_crc5(d11);
            bus_wr(base_addr, {dpid, {c5, d11[10:8]}, d11[7:0], pid}, 4'hF);
        end
    endtask

    integer fail_cnt = 0;
    integer i;
    reg [31:0] v, st;

    initial begin
        rst_n = 0;
        repeat (10) @(posedge clk);
        rst_n = 1;
        repeat (5) @(posedge clk);

        // 1. Test 8-bit BRAM 32-bit word & byte-enable writes/reads
        bus_wr(32'h0000_0100, 32'hDEADBEEF, 4'hF);
        bus_wr(32'h0000_0100, 32'h00CA0000, 4'b0100); // byte 2 only -> DECA_BEEF
        bus_rd(32'h0000_0100, v);
        if (v !== 32'hDECABEEF) begin
            $display("FAIL [BRAM_8BIT]: got %08x exp DECABEEF", v);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [BRAM_8BIT]: 32b/8b write+read OK");

        // 2. Attach FS device & verify 4 us filter
        dev_is_fs   = 1'b1;
        dev_present = 1'b1;
        bus_wr(32'h1000_0000, 32'h0000_0004, 4'hF); // root_fs=1
        repeat (400) @(posedge clk);
        bus_rd(32'h1000_0000, v);
        if (v[14:13] !== 2'b11) begin
            $display("FAIL [ATTACH_FS]: USB_STAT=%08x", v);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [ATTACH_FS]: attached=1 fs=1");

        // 3. SOF + CRC5 verification
        bus_wr(32'h1000_0000, 32'h0000_0006, 4'hF); // root_fs=1, sof_en=1
        repeat (50000) @(posedge clk);
        if (sof_rx_cnt < 1 || !crc5_ok_all) begin
            $display("FAIL [FS_SOF]: sof=%0d crc5_ok=%b", sof_rx_cnt, crc5_ok_all);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [FS_SOF]: %0d SOF(s) w/ valid CRC5", sof_rx_cnt);

        // 4. FS SETUP (3B Token + 1B DATA0 + 8B payload at 0x0200) -> ACK
        write_tok(32'h0000_0200, 8'h2D, 7'd0, 4'd0, 8'hC3);
        bus_wr(32'h0000_0204, 32'h0100_0680, 4'hF);
        bus_wr(32'h0000_0208, 32'h0008_0000, 4'hF);
        bus_wr(32'h1000_0004, 32'h0000_0200, 4'hF); // USB_DMA_ADDR = 0x200
        resp_mode = 3'd1; // ACK
        bus_wr(32'h1000_0008, (32'd8 << 3) | 32'h3, 4'hF); // tx_len=8, fs=1, is_tx=1
        wait_xfer_done(st);
        if (st[3:1] !== 3'd0 || !crc5_ok_all || !data_crc16_ok) begin
            $display("FAIL [FS_SETUP_DMA]: st=%08x crc5=%b crc16=%b", st, crc5_ok_all, data_crc16_ok);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [FS_SETUP_DMA]: ACK w/ valid CRC5 & direct-shift CRC16");

        // 5. FS IN 64 bytes -> Token at 0x02FD (3B) -> received payload lands aligned at 0x0300!
        resp_mode     = 3'd2;
        resp_data_pid = 8'h4B; // DATA1
        resp_data_len = 64;
        for (i = 0; i < 64; i = i + 1) resp_payload[i] = 8'hA0 ^ i[7:0];
        ack_rx_cnt = 0;
        // Put 3-byte IN token (addr=3, ep=1) at 0x02FD..0x02FF so RX DMA starts at 0x0300!
        begin : blk_in_tok
            reg [10:0] d11; reg [4:0] c5;
            d11 = {4'd1, 7'd3}; c5 = ref_crc5(d11);
            bus_wr(32'h0000_02FC, {{c5, d11[10:8]}, d11[7:0], 8'h69, 8'h00}, 4'b1110);
        end
        bus_wr(32'h1000_0004, 32'h0000_02FD, 4'hF);
        bus_wr(32'h1000_0008, 32'h2, 4'hF); // fs=1, is_tx=0 (IN)
        wait_xfer_done(st);
        if (st[3:1] !== 3'd0 || st[10:4] !== 7'd64 || ack_rx_cnt != 1) begin
            $display("FAIL [FS_IN_64B_DMA]: st=%08x ack=%0d", st, ack_rx_cnt);
            fail_cnt = fail_cnt + 1;
        end else begin
            for (i = 0; i < 16; i = i + 1) begin
                bus_rd(32'h0000_0300 + (i * 4), v);
                if (v[7:0]   !== (8'hA0 ^ (i*4 + 0)) ||
                    v[15:8]  !== (8'hA0 ^ (i*4 + 1)) ||
                    v[23:16] !== (8'hA0 ^ (i*4 + 2)) ||
                    v[31:24] !== (8'hA0 ^ (i*4 + 3))) begin
                    $display("FAIL [FS_IN_64B_DMA]: word %0d got %08x", i, v);
                    fail_cnt = fail_cnt + 1;
                end
            end
            $display("PASS [FS_IN_64B_DMA]: 64B zero-copy BRAM DMA + HW ACK OK");
            // STAT.rx_len must stay valid until the next USB_XFER, whatever SOFs do meanwhile
            repeat (110000) @(posedge clk);
            bus_rd(32'h1000_0000, v);
            if (v[10:4] !== 7'd64) begin
                $display("FAIL [RX_LEN_HOLD]: rx_len=%0d after SOF, exp 64", v[10:4]);
                fail_cnt = fail_cnt + 1;
            end else $display("PASS [RX_LEN_HOLD]: rx_len survives SOF");
        end

        // 6. FS OUT ZLP (len=0) -> ACK
        write_tok(32'h0000_0220, 8'hE1, 7'd3, 4'd0, 8'h4B);
        bus_wr(32'h1000_0004, 32'h0000_0220, 4'hF);
        resp_mode = 3'd1;
        bus_wr(32'h1000_0008, 32'h3, 4'hF); // tx_len=0, fs=1, is_tx=1
        wait_xfer_done(st);
        if (st[3:1] !== 3'd0 || !data_crc16_ok) begin
            $display("FAIL [FS_OUT_ZLP]: st=%08x crc16=%b", st, data_crc16_ok);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [FS_OUT_ZLP]: ACK");

        // 7. NAK / STALL / TIMEOUT / BAD_CRC
        write_tok(32'h0000_0230, 8'h69, 7'd3, 4'd0, 8'h00);

        resp_mode = 3'd3;
        bus_wr(32'h1000_0004, 32'h0000_0230, 4'hF);
        bus_wr(32'h1000_0008, 32'h2, 4'hF);
        wait_xfer_done(st);
        if (st[3:1] !== 3'd1) begin $display("FAIL [NAK]: st=%08x", st); fail_cnt = fail_cnt + 1; end
        else $display("PASS [FS_NAK]");

        resp_mode = 3'd4;
        bus_wr(32'h1000_0004, 32'h0000_0230, 4'hF);
        bus_wr(32'h1000_0008, 32'h2, 4'hF);
        wait_xfer_done(st);
        if (st[3:1] !== 3'd2) begin $display("FAIL [STALL]: st=%08x", st); fail_cnt = fail_cnt + 1; end
        else $display("PASS [FS_STALL]");

        resp_mode = 3'd0;
        bus_wr(32'h1000_0004, 32'h0000_0230, 4'hF);
        bus_wr(32'h1000_0008, 32'h2, 4'hF);
        wait_xfer_done(st);
        if (st[3:1] !== 3'd3) begin $display("FAIL [TIMEOUT]: st=%08x", st); fail_cnt = fail_cnt + 1; end
        else $display("PASS [FS_TIMEOUT]");

        resp_mode = 3'd5;
        resp_data_len = 8;
        ack_rx_cnt = 0;
        bus_wr(32'h1000_0004, 32'h0000_0230, 4'hF);
        bus_wr(32'h1000_0008, 32'h2, 4'hF);
        wait_xfer_done(st);
        if (st[3:1] !== 3'd4 || ack_rx_cnt != 0) begin
            $display("FAIL [BAD_CRC]: st=%08x ack=%0d", st, ack_rx_cnt);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [FS_BAD_CRC]: rejected cleanly, no ACK");

        // 8. Low-Speed (1.5 Mbps) IN 8 bytes
        dev_is_fs = 1'b0;
        bus_wr(32'h1000_0000, 32'h0000_0000, 4'hF); // root_fs=0
        repeat (400) @(posedge clk);
        bus_rd(32'h1000_0000, v);
        if (v[14:13] !== 2'b01) begin $display("FAIL [ATTACH_LS]: %08x", v); fail_cnt = fail_cnt + 1; end
        else $display("PASS [ATTACH_LS]: attached=1 fs=0");

        resp_mode     = 3'd2;
        resp_data_pid = 8'hC3;
        resp_data_len = 8;
        for (i = 0; i < 8; i = i + 1) resp_payload[i] = 8'h31 + i[7:0];
        ack_rx_cnt = 0;
        begin : blk_ls_tok
            reg [10:0] d11; reg [4:0] c5;
            d11 = {4'd1, 7'd1}; c5 = ref_crc5(d11);
            bus_wr(32'h0000_037C, {{c5, d11[10:8]}, d11[7:0], 8'h69, 8'h00}, 4'b1110);
        end
        bus_wr(32'h1000_0004, 32'h0000_037D, 4'hF);
        bus_wr(32'h1000_0008, 32'h0, 4'hF); // fs=0 (LS), is_tx=0 (IN)
        wait_xfer_done(st);
        bus_rd(32'h0000_0380, v);
        if (st[3:1] !== 3'd0 || st[10:4] !== 7'd8 || ack_rx_cnt != 1 || v !== 32'h34333231) begin
            $display("FAIL [LS_IN_8B]: st=%08x ack=%0d v=%08x", st, ack_rx_cnt, v);
            fail_cnt = fail_cnt + 1;
        end else $display("PASS [LS_IN_8B]: 8B LS DMA + HW ACK OK");

        if (fail_cnt == 0) begin
            $display("ALL V02 PHY/SIE/DMA UNIT TESTS PASSED!");
            $finish(0);
        end else begin
            $display("TESTS FAILED: %0d", fail_cnt);
            $finish(1);
        end
    end
endmodule
