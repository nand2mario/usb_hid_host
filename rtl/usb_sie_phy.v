// usb_sie_phy.v : Fused Ultra-Compact Half-Duplex USB 2.0 FS/LS/PRE Host SIE + GPIO PHY
//
// Zero vendor primitives. Single 48 MHz clock domain.
// Co-designed with SERV + 8-bit BRAM zero-copy DMA:
//   - Software writes 3-byte Token [PID, b0, b1] (and [DATA_PID, payload...] for OUT/SETUP)
//     into BRAM at USB_DMA_ADDR; hardware streams DMA bytes, shifts out ~crc16_reg[0] directly
//     for 16 bits, checks RX CRC16, & auto-ACKs.
//   - Single packet-launch state (S_GAP) shared by S_IDLE (wait_cnt=7'h7F -> 0-clk launch),
//     inter-packet turnaround, and Hub PRE preamble.
//   - All shared half-duplex counters (bit_tmr, bit_cnt, byte_cnt, wait_cnt) count UP (+1) ONLY.
//   - Free-running {ms_cnt[10:0], sof_us[9:0]} serves as both 1.000 ms SOF generator and timer.

`default_nettype none

module usb_sie_phy #(
    parameter integer ADDR_W         = 13,
    parameter [0:0]   ENABLE_HUB_PRE = 1'b1
) (
    input  wire              clk,          // 48 MHz
    input  wire              rst_n,

    // Raw 3.3V USB pins
    input  wire              usb_dp_i,
    input  wire              usb_dm_i,
    output reg               usb_dp_o,
    output reg               usb_dm_o,
    output reg               usb_oe,

    // Slim 2-read / 3-write MMIO interface (0x1000_0000 .. 0x1000_000B)
    input  wire              reg_sel,
    input  wire              reg_we,
    input  wire [3:2]        reg_addr,
    input  wire [31:0]       reg_wdata,
    output wire [31:0]       reg_rdata,

    // Zero-copy byte-DMA to unified 8-bit BRAM
    output wire              dma_req,
    output wire              dma_we,
    output reg  [ADDR_W-1:0] dma_addr,
    output wire [7:0]        dma_wdata,
    input  wire [7:0]        dma_rdata,
    input  wire              dma_ack,

    // Status outputs
    output wire              dev_attached,
    output wire              dev_fs
);

    localparam [3:0]
        NIB_DATA0 = 4'h3, // 8'hC3
        NIB_DATA1 = 4'hB, // 8'h4B
        NIB_ACK   = 4'h2, // 8'hD2
        NIB_NAK   = 4'hA, // 8'h5A
        NIB_STALL = 4'hE; // 8'h1E

    localparam [2:0]
        RES_ACK     = 3'd0,
        RES_NAK     = 3'd1,
        RES_STALL   = 3'd2,
        RES_TIMEOUT = 3'd3,
        RES_CRC_ERR = 3'd4,
        RES_PID_ERR = 3'd5;

    // =========================================================================
    // 1. Input Synchronizer & Line State Decoding
    // =========================================================================
    reg [1:0] dp_sync, dm_sync;
    always @(posedge clk) begin
        if (!rst_n) begin
            dp_sync <= 2'b00;
            dm_sync <= 2'b00;
        end else begin
            dp_sync <= {dp_sync[0], usb_dp_i};
            dm_sync <= {dm_sync[0], usb_dm_i};
        end
    end

    reg ctrl_reset, ctrl_sof_en, ctrl_root_fs;

    wire       dp_s       = dp_sync[1];
    wire       dm_s       = dm_sync[1];
    wire [1:0] line_state = {dp_s, dm_s};
    wire       line_se0   = (~dp_s) & (~dm_s);
    wire       line_se1   = dp_s & dm_s;
    wire       line_j     = ctrl_root_fs ? (dp_s & ~dm_s) : (~dp_s & dm_s);
    wire       line_k     = ctrl_root_fs ? (~dp_s & dm_s) : (dp_s & ~dm_s);

    wire [1:0] drv_j      = ctrl_root_fs ? 2'b10 : 2'b01;
    wire [1:0] drv_k      = ctrl_root_fs ? 2'b01 : 2'b10;

    // =========================================================================
    // 2. Shared 1 us Prescaler + Free-Running {ms_cnt, sof_us} + 4 us Attach Filter
    // =========================================================================
    reg [5:0]  us_presc;
    reg [9:0]  sof_us;
    reg [10:0] ms_cnt;
    reg        sof_pending;

    wire us_tick = (us_presc == 6'd47);

    reg        xfer_is_tx;   // 0 = IN, 1 = OUT/SETUP
    reg        xfer_fs;      // 1 = 12 Mbps, 0 = 1.5 Mbps
    reg        xfer_pre;     // 1 = emit FS PRE before LS packets
    reg [6:0]  xfer_tx_len;  // 0..64 payload bytes (after DATA_PID)
    reg        xfer_req;

    reg        stat_busy;
    reg [2:0]  stat_res;

    reg [1:0]  prev_line;
    reg        attach_r, attach_fs_r;
    reg [2:0]  attach_cnt;

    assign dev_attached = attach_r;
    assign dev_fs       = attach_fs_r;

    // =========================================================================
    // 3. Unified Half-Duplex SIE + PHY State Machine & Up-Only Shared Counters
    // =========================================================================
    localparam [1:0]
        PH_SOF  = 2'd0,
        PH_TOK  = 2'd1,
        PH_DATA = 2'd2,
        PH_ACK  = 2'd3;

    localparam [3:0]
        S_IDLE     = 4'd0,
        S_GAP      = 4'd1,
        S_TX_BITS  = 4'd2,
        S_TX_STUFF = 4'd3,
        S_TX_EOP0  = 4'd4,
        S_TX_EOP1  = 4'd5,
        S_TX_EOPJ  = 4'd6,
        S_TX_TURN  = 4'd7,
        S_RX_WAIT  = 4'd8,
        S_RX_SYNC  = 4'd9,
        S_RX_DATA  = 4'd10,
        S_RX_END   = 4'd11;

    reg [3:0]  st;
    reg [1:0]  phase;
    reg        pre_active;
    wire       pre_act = ENABLE_HUB_PRE & pre_active;
    reg        cur_fs;

    reg [4:0]  bit_tmr;      // Counts UP 0..bit_max
    reg [2:0]  bit_cnt;      // Counts UP 0..7
    reg [2:0]  ones_cnt;
    reg        nrzi_r;
    reg        rx_last_jk;
    reg [7:0]  sreg;

    reg [6:0]  byte_cnt;     // Counts UP (+1) ONLY. STAT.rx_len after an IN, so SOF must not use it
    reg [1:0]  sof_cnt;      // SOF bytes sent (0..3)
    reg [1:0]  crc_st;       // 3=awaiting DATA_PID, 2=payload+2 CRC left, 1=CRC_HI left, 0=none
    reg        tx_crc_mode;  // 1 = shifting ~crc16_reg[0] directly out to bus!
    reg        crc16_en;     // 1 = stepping CRC16 LFSR on TX payload bits
    reg [15:0] crc16_reg;
    reg [6:0]  wait_cnt;     // Counts UP to 7'h7F
    reg        got_pid;
    reg        rx_byte_rdy;
    reg [3:0]  rx_pid_nib;

    wire [4:0] bit_max      = cur_fs ? 5'd3  : 5'd31;
    wire [4:0] bit_pre      = cur_fs ? 5'd2  : 5'd30;
    wire [4:0] rx_sample_pt = cur_fs ? 5'd2  : 5'd16;
    wire       tx_tick      = (bit_tmr == bit_max);
    wire       rx_is_jk     = line_j | line_k;
    wire       rx_edge      = rx_is_jk && (line_j != rx_last_jk);
    wire       rx_sample    = (bit_tmr == rx_sample_pt);
    wire       rx_in_bit    = (line_j == nrzi_r);

    // Transmitted bit is ~crc16_reg[0] during CRC tail, else sreg[0]
    wire       tx_bit       = tx_crc_mode ? (~crc16_reg[0]) : sreg[0];

    wire rx_dma_ok  = (!byte_cnt[6] && (byte_cnt[5:1] != 5'b11111)) || (&byte_cnt[6:1]);
    wire rx_len_ok  = (!byte_cnt[6]) || (byte_cnt[5:0] == 6'd0);

    wire use_tx_dma = !pre_act && (phase == PH_TOK || phase == PH_DATA);
    wire tx_dma_rd  = (st == S_TX_BITS) && (&bit_cnt) && (bit_tmr == bit_pre) &&
                      (ones_cnt != 3'd6) && !got_pid && (byte_cnt != 7'd0) && use_tx_dma;
    wire rx_dma_wr  = (st == S_RX_DATA || st == S_RX_END) && rx_byte_rdy &&
                      got_pid && !xfer_is_tx && rx_dma_ok;

    assign dma_req   = tx_dma_rd | rx_dma_wr;
    assign dma_we    = rx_dma_wr;
    assign dma_wdata = sreg;

    // Shared 1-bit CRC16 LFSR (when tx_crc_mode=1, crc16_fb=0 so it pure-shifts right!)
    wire crc16_tx_step = (st == S_TX_BITS) && tx_tick && (ones_cnt != 3'd6) && (crc16_en | tx_crc_mode);
    wire crc16_rx_step = (st == S_RX_DATA) && rx_sample && !line_se0 && !line_se1 &&
                         (ones_cnt != 3'd6) && got_pid;
    wire crc16_fb      = tx_crc_mode ? 1'b0 : (crc16_reg[0] ^ ((st == S_RX_DATA) ? rx_in_bit : sreg[0]));

    wire [6:0] gap_init = xfer_fs ? (~7'd10) : (~7'd80);
    wire [6:0] to_init  = xfer_fs ? (~7'd12) : (~7'd55);

    wire [7:0] fixed_tx_byte = (sof_cnt == 2'd0) ? 8'hA5 :
                               (sof_cnt == 2'd1) ? 8'h00 : 8'h10;
    wire       tx_more       = (phase == PH_SOF) ? (sof_cnt != 2'd3) : (byte_cnt != 7'd0);

    always @(posedge clk) begin
        if (!rst_n) begin
            us_presc     <= 6'd0;
            sof_us       <= 10'd0;
            ms_cnt       <= 11'd0;
            sof_pending  <= 1'b0;
            ctrl_reset   <= 1'b0;
            ctrl_sof_en  <= 1'b0;
            ctrl_root_fs <= 1'b1;
            xfer_is_tx   <= 1'b0;
            xfer_fs      <= 1'b1;
            xfer_pre     <= 1'b0;
            xfer_tx_len  <= 7'd0;
            xfer_req     <= 1'b0;
            stat_busy    <= 1'b0;
            stat_res     <= RES_TIMEOUT;
            prev_line    <= 2'b00;
            attach_r     <= 1'b0;
            attach_fs_r  <= 1'b0;
            attach_cnt   <= 3'd0;
            st           <= S_IDLE;
            phase        <= PH_SOF;
            pre_active   <= 1'b0;
            cur_fs       <= 1'b1;
            bit_tmr      <= 5'd0;
            bit_cnt      <= 3'd0;
            ones_cnt     <= 3'd0;
            nrzi_r       <= 1'b1;
            rx_last_jk   <= 1'b1;
            sreg         <= 8'h00;
            byte_cnt     <= 7'd0;
            sof_cnt      <= 2'd0;
            crc_st       <= 2'd0;
            tx_crc_mode  <= 1'b0;
            crc16_en     <= 1'b0;
            crc16_reg    <= 16'hFFFF;
            wait_cnt     <= 7'd0;
            got_pid      <= 1'b0;
            rx_byte_rdy  <= 1'b0;
            rx_pid_nib   <= 4'h0;
            dma_addr     <= {ADDR_W{1'b0}};
            usb_oe       <= 1'b0;
            usb_dp_o     <= 1'b0;
            usb_dm_o     <= 1'b0;
        end else begin
            rx_byte_rdy <= 1'b0;

            if (dma_ack)
                dma_addr <= dma_addr + 1'b1;

            if (crc16_tx_step || crc16_rx_step)
                crc16_reg <= {1'b0, crc16_reg[15:1]} ^ (crc16_fb ? 16'hA001 : 16'h0000);

            if (rx_byte_rdy && !got_pid) begin
                got_pid    <= 1'b1;
                rx_pid_nib <= (sreg[7:4] == ~sreg[3:0]) ? sreg[3:0] : 4'h0;
            end

            // 1 us prescaler & free-running {ms_cnt, sof_us}
            if (us_tick) begin
                us_presc <= 6'd0;
                if (sof_us == 10'd999) begin
                    sof_us <= 10'd0;
                    ms_cnt <= ms_cnt + 11'd1;
                    if (ctrl_sof_en && !ctrl_reset)
                        sof_pending <= 1'b1;
                end else begin
                    sof_us <= sof_us + 10'd1;
                end
            end else begin
                us_presc <= us_presc + 6'd1;
            end
            if (!ctrl_sof_en || ctrl_reset)
                sof_pending <= 1'b0;

            // 4 us attach / speed filter
            if (ctrl_reset || (st != S_IDLE) || stat_busy) begin
                attach_cnt <= 3'd0;
            end else if (line_state != prev_line) begin
                prev_line  <= line_state;
                attach_cnt <= 3'd0;
            end else if (us_tick && attach_cnt != 3'd7) begin
                attach_cnt <= attach_cnt + 3'd1;
                if (attach_cnt == 3'd4) begin
                    if (line_state == 2'b00) begin
                        attach_r <= 1'b0;
                    end else if (line_state == 2'b10 || line_state == 2'b01) begin
                        attach_r    <= 1'b1;
                        attach_fs_r <= line_state[1];
                    end
                end
            end

            // MMIO writes
            if (reg_sel && reg_we) begin
                case (reg_addr)
                    2'd0: begin
                        ctrl_reset   <= reg_wdata[0];
                        ctrl_sof_en  <= reg_wdata[1];
                        ctrl_root_fs <= reg_wdata[2];
                    end
                    2'd1: dma_addr <= reg_wdata[ADDR_W-1:0];
                    2'd2: begin
                        if (!stat_busy && !ctrl_reset) begin
                            xfer_is_tx  <= reg_wdata[0];
                            xfer_fs     <= reg_wdata[1];
                            xfer_pre    <= ENABLE_HUB_PRE ? reg_wdata[2] : 1'b0;
                            xfer_tx_len <= reg_wdata[9:3];
                            xfer_req    <= 1'b1;
                            stat_busy   <= 1'b1;
                        end
                    end
                    default: ;
                endcase
            end

            if (ctrl_reset) begin
                st                   <= S_IDLE;
                xfer_req             <= 1'b0;
                stat_busy            <= 1'b0;
                crc16_en             <= 1'b0;
                tx_crc_mode          <= 1'b0;
                usb_oe               <= 1'b1;
                {usb_dp_o, usb_dm_o} <= 2'b00;
            end else begin
                case (st)
                    S_IDLE: begin
                        usb_oe      <= 1'b0;
                        crc16_en    <= 1'b0;
                        tx_crc_mode <= 1'b0;
                        pre_active  <= 1'b0;
                        if (sof_pending) begin
                            sof_pending <= 1'b0;
                            phase       <= PH_SOF;
                            cur_fs      <= ctrl_root_fs;
                            if (!ctrl_root_fs) begin
                                usb_oe               <= 1'b1;
                                {usb_dp_o, usb_dm_o} <= 2'b00;
                                bit_tmr              <= 5'd0;
                                st                   <= S_TX_EOP1;
                            end else begin
                                wait_cnt <= 7'h7F; // Launch immediately via S_GAP!
                                st       <= S_GAP;
                            end
                        end else if (xfer_req && (!ctrl_sof_en || (sof_us[9:7] != 3'b111))) begin
                            xfer_req <= 1'b0;
                            phase    <= PH_TOK;
                            wait_cnt <= 7'h7F; // Launch immediately via S_GAP!
                            st       <= S_GAP;
                        end
                    end

                    S_GAP: begin
                        if (!(&wait_cnt)) begin
                            wait_cnt <= wait_cnt + 7'd1;
                        end else begin
                            usb_oe               <= 1'b1;
                            {usb_dp_o, usb_dm_o} <= drv_k;
                            sreg                 <= 8'b0100_0000;
                            bit_tmr              <= 5'd0;
                            bit_cnt              <= 3'd1;
                            ones_cnt             <= 3'd0;
                            nrzi_r               <= 1'b0;
                            crc16_en             <= 1'b0;
                            tx_crc_mode          <= 1'b0;
                            crc16_reg            <= 16'hFFFF;
                            if (!pre_act && (phase != PH_SOF) && ENABLE_HUB_PRE && xfer_pre && !xfer_fs) begin
                                pre_active <= 1'b1;
                                cur_fs     <= 1'b1;
                                got_pid    <= 1'b1; // 1 fixed byte (0x3C), preserves byte_cnt!
                                crc_st     <= 2'd0;
                            end else begin
                                pre_active <= 1'b0;
                                cur_fs     <= (phase == PH_SOF) ? ctrl_root_fs : xfer_fs;
                                if (phase == PH_SOF || phase == PH_TOK) begin
                                    got_pid  <= 1'b0;
                                    sof_cnt  <= 2'd0;
                                    if (phase == PH_TOK)
                                        byte_cnt <= 7'd125;
                                    crc_st   <= 2'd0;
                                end else if (phase == PH_DATA) begin
                                    got_pid  <= 1'b0;
                                    byte_cnt <= ~xfer_tx_len;
                                    crc_st   <= 2'd3;
                                end else begin
                                    // PH_ACK: 1 fixed byte (0xD2), preserves byte_cnt (rx_len)!
                                    got_pid <= 1'b1;
                                    crc_st  <= 2'd0;
                                end
                            end
                            st <= S_TX_BITS;
                        end
                    end

                    S_TX_BITS: begin
                        if (!tx_tick) begin
                            bit_tmr <= bit_tmr + 5'd1;
                        end else begin
                            bit_tmr <= 5'd0;
                            if (ones_cnt == 3'd6) begin
                                nrzi_r               <= ~nrzi_r;
                                {usb_dp_o, usb_dm_o} <= (~nrzi_r) ? drv_j : drv_k;
                                ones_cnt             <= 3'd0;
                            end else begin
                                if (tx_bit) begin
                                    {usb_dp_o, usb_dm_o} <= nrzi_r ? drv_j : drv_k;
                                    ones_cnt             <= ones_cnt + 3'd1;
                                end else begin
                                    nrzi_r               <= ~nrzi_r;
                                    {usb_dp_o, usb_dm_o} <= (~nrzi_r) ? drv_j : drv_k;
                                    ones_cnt             <= 3'd0;
                                end

                                if (&bit_cnt) begin
                                    if (got_pid) begin
                                        sreg    <= pre_act ? 8'h3C : 8'hD2;
                                        bit_cnt <= 3'd0;
                                        got_pid <= 1'b0;
                                    end else if (!(pre_act || phase == PH_ACK) && tx_more) begin
                                        sreg     <= use_tx_dma ? dma_rdata : fixed_tx_byte;
                                        bit_cnt  <= 3'd0;
                                        if (phase == PH_SOF) sof_cnt  <= sof_cnt + 2'd1;
                                        else                 byte_cnt <= byte_cnt + 7'd1;
                                        if (!pre_act && phase == PH_DATA) begin
                                            if (crc_st == 2'd3) crc_st   <= 2'd2;
                                            else                crc16_en <= 1'b1;
                                        end
                                    end else if (crc_st != 2'd0) begin
                                        crc16_en    <= 1'b0;
                                        tx_crc_mode <= 1'b1;
                                        bit_cnt     <= 3'd0;
                                        crc_st      <= crc_st - 2'd1;
                                    end else if (tx_bit && (ones_cnt == 3'd5)) begin
                                        tx_crc_mode <= 1'b0;
                                        st          <= S_TX_STUFF;
                                    end else begin
                                        tx_crc_mode <= 1'b0;
                                        st          <= pre_act ? S_TX_EOPJ : S_TX_EOP0;
                                    end
                                end else begin
                                    if (!tx_crc_mode)
                                        sreg <= {1'b0, sreg[7:1]};
                                    bit_cnt <= bit_cnt + 3'd1;
                                end
                            end
                        end
                    end

                    S_TX_STUFF: begin
                        if (!tx_tick) bit_tmr <= bit_tmr + 5'd1;
                        else begin
                            bit_tmr              <= 5'd0;
                            nrzi_r               <= ~nrzi_r;
                            {usb_dp_o, usb_dm_o} <= (~nrzi_r) ? drv_j : drv_k;
                            ones_cnt             <= 3'd0;
                            st                   <= pre_act ? S_TX_EOPJ : S_TX_EOP0;
                        end
                    end

                    S_TX_EOP0: begin
                        if (!tx_tick) bit_tmr <= bit_tmr + 5'd1;
                        else begin
                            bit_tmr              <= 5'd0;
                            {usb_dp_o, usb_dm_o} <= 2'b00;
                            st                   <= S_TX_EOP1;
                        end
                    end

                    S_TX_EOP1: begin
                        if (!tx_tick) bit_tmr <= bit_tmr + 5'd1;
                        else begin
                            bit_tmr              <= 5'd0;
                            {usb_dp_o, usb_dm_o} <= 2'b00;
                            st                   <= S_TX_EOPJ;
                        end
                    end

                    S_TX_EOPJ: begin
                        if (!tx_tick) bit_tmr <= bit_tmr + 5'd1;
                        else begin
                            bit_tmr              <= 5'd0;
                            {usb_dp_o, usb_dm_o} <= drv_j;
                            st                   <= S_TX_TURN;
                        end
                    end

                    S_TX_TURN: begin
                        if (!tx_tick) begin
                            bit_tmr <= bit_tmr + 5'd1;
                        end else begin
                            bit_tmr <= 5'd0;
                            usb_oe  <= 1'b0;
                            if (pre_act) begin
                                wait_cnt <= ~7'd20;
                                st       <= S_GAP;
                            end else if (phase == PH_SOF) begin
                                st <= S_IDLE;
                            end else if (phase == PH_ACK) begin
                                stat_res  <= RES_ACK;
                                stat_busy <= 1'b0;
                                st        <= S_IDLE;
                            end else if (phase == PH_TOK && xfer_is_tx) begin
                                phase    <= PH_DATA;
                                wait_cnt <= gap_init;
                                st       <= S_GAP;
                            end else begin
                                wait_cnt   <= to_init;
                                bit_cnt    <= 3'd5;
                                rx_last_jk <= 1'b1;
                                got_pid    <= 1'b0;
                                crc16_reg  <= 16'hFFFF;
                                byte_cnt   <= 7'h7E; // -2 -> rx_len at EOP
                                st         <= S_RX_WAIT;
                            end
                        end
                    end

                    S_RX_WAIT: begin
                        if (bit_cnt != 3'd0) begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end else if (line_k) begin
                            rx_last_jk <= 1'b0;
                            nrzi_r     <= 1'b1;
                            bit_tmr    <= 5'd1;
                            ones_cnt   <= 3'd0;
                            st         <= S_RX_SYNC;
                        end else if (&wait_cnt) begin
                            stat_res  <= RES_TIMEOUT;
                            stat_busy <= 1'b0;
                            st        <= S_IDLE;
                        end else if (us_tick) begin
                            wait_cnt <= wait_cnt + 7'd1;
                        end
                    end

                    S_RX_SYNC: begin
                        if (rx_edge) begin
                            rx_last_jk <= line_j;
                            bit_tmr    <= 5'd1;
                        end else if (tx_tick) begin
                            bit_tmr <= 5'd0;
                        end else begin
                            bit_tmr <= bit_tmr + 5'd1;
                        end

                        if (rx_sample) begin
                            if (line_se0 || line_se1) begin
                                st <= S_RX_WAIT;
                            end else if (rx_in_bit) begin
                                if (!line_j && (|ones_cnt[2:1])) begin
                                    bit_cnt  <= 3'd0;
                                    ones_cnt <= 3'd1;
                                    st       <= S_RX_DATA;
                                end else begin
                                    st <= S_RX_WAIT;
                                end
                            end else begin
                                nrzi_r <= line_j;
                                if (!(&ones_cnt))
                                    ones_cnt <= ones_cnt + 3'd1;
                            end
                        end
                    end

                    S_RX_DATA: begin
                        if (rx_byte_rdy && got_pid && !xfer_is_tx && (byte_cnt != 7'd65))
                            byte_cnt <= byte_cnt + 7'd1;

                        if (rx_edge) begin
                            rx_last_jk <= line_j;
                            bit_tmr    <= 5'd1;
                        end else if (tx_tick) begin
                            bit_tmr <= 5'd0;
                        end else begin
                            bit_tmr <= bit_tmr + 5'd1;
                        end

                        if (rx_sample) begin
                            if (line_se0) begin
                                if (bit_cnt != 3'd0) begin
                                    stat_res <= RES_CRC_ERR;
                                    phase    <= PH_SOF;
                                end else if (!xfer_is_tx) begin
                                    if (rx_pid_nib == NIB_NAK) begin
                                        stat_res <= RES_NAK; phase <= PH_SOF;
                                    end else if (rx_pid_nib == NIB_STALL) begin
                                        stat_res <= RES_STALL; phase <= PH_SOF;
                                    end else if ((rx_pid_nib == NIB_DATA0 || rx_pid_nib == NIB_DATA1) && rx_len_ok) begin
                                        if (crc16_reg == 16'hB001) phase <= PH_ACK;
                                        else begin stat_res <= RES_CRC_ERR; phase <= PH_SOF; end
                                    end else begin
                                        stat_res <= RES_PID_ERR; phase <= PH_SOF;
                                    end
                                end else begin
                                    if (rx_pid_nib == NIB_ACK)        stat_res <= RES_ACK;
                                    else if (rx_pid_nib == NIB_NAK)   stat_res <= RES_NAK;
                                    else if (rx_pid_nib == NIB_STALL) stat_res <= RES_STALL;
                                    else                              stat_res <= RES_PID_ERR;
                                    phase <= PH_SOF;
                                end
                                st <= S_RX_END;
                            end else if (line_se1 || (rx_in_bit && ones_cnt == 3'd6)) begin
                                stat_res <= RES_CRC_ERR;
                                phase    <= PH_SOF;
                                st       <= S_RX_END;
                            end else if (!rx_in_bit && ones_cnt == 3'd6) begin
                                nrzi_r   <= line_j;
                                ones_cnt <= 3'd0;
                            end else begin
                                if (rx_in_bit) begin
                                    ones_cnt <= ones_cnt + 3'd1;
                                end else begin
                                    nrzi_r   <= line_j;
                                    ones_cnt <= 3'd0;
                                end
                                sreg    <= {rx_in_bit, sreg[7:1]};
                                bit_cnt <= bit_cnt + 3'd1;
                                if (&bit_cnt)
                                    rx_byte_rdy <= 1'b1;
                            end
                        end
                    end

                    S_RX_END: begin
                        if (rx_byte_rdy && got_pid && !xfer_is_tx && (byte_cnt != 7'd65))
                            byte_cnt <= byte_cnt + 7'd1;

                        if (line_j) begin
                            if (phase == PH_ACK) begin
                                wait_cnt <= gap_init;
                                st       <= S_GAP;
                            end else begin
                                stat_busy <= 1'b0;
                                st        <= S_IDLE;
                            end
                        end
                    end

                    default: st <= S_IDLE;
                endcase
            end
        end
    end

    // Slim 1-bit MMIO readback mux: 0x00 = STAT+LINE, 0x04 = {ms_cnt[10:0], sof_us[9:0]}
    assign reg_rdata = reg_addr[2] ? {11'd0, ms_cnt, sof_us}
                                   : {17'd0, attach_fs_r, attach_r, line_state, byte_cnt, stat_res, stat_busy};

endmodule
`default_nettype wire
