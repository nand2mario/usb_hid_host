// usb_phy_gpio.v : Portable 48 MHz USB 2.0 Full-Speed (12 Mbps) & Low-Speed (1.5 Mbps) GPIO PHY
//
// Zero vendor primitives. Single 48 MHz clock domain:
//   - cfg_fs     : bit rate  (1 = FS 4 clks/bit, 0 = LS 32 clks/bit)
//   - cfg_pol_fs : J/K polarity (1 = FS root port J={1,0}, 0 = LS root port J={0,1})
//   - Exports tx_bit_valid/val & rx_bit_valid/val so usb_sie_host shares 1 bit-serial CRC16 LFSR.

`default_nettype none

module usb_phy_gpio (
    input  wire       clk,          // 48 MHz
    input  wire       rst_n,

    // Raw USB pins
    input  wire       usb_dp_i,
    input  wire       usb_dm_i,
    output reg        usb_dp_o,
    output reg        usb_dm_o,
    output reg        usb_oe,

    // Mode & bus state control
    input  wire       cfg_fs,       // Bit rate: 1 = FS (12 Mbps), 0 = LS (1.5 Mbps)
    input  wire       cfg_pol_fs,   // Line J/K polarity: 1 = FS root, 0 = LS root
    input  wire       bus_reset,    // Drive SE0 continuously

    // Synchronized line status
    output wire [1:0] line_state,   // {dp_s, dm_s}

    // TX byte & bit stream
    input  wire       tx_start,     // Pulse to begin packet (SYNC + bytes + EOP)
    input  wire       tx_keepalive, // Pulse to emit LS Keep-Alive (2x SE0 + 1x J)
    input  wire       tx_no_eop,    // For PRE PID: end in J idle without SE0 EOP
    input  wire       tx_valid,     // High while tx_data has another byte to send
    input  wire [7:0] tx_data,
    output reg        tx_ready,     // 1-cycle pulse when tx_data is consumed
    output wire       tx_busy,
    output wire       tx_bit_valid, // Combinational strobe per non-stuffed TX bit (for CRC16)
    output wire       tx_bit_val,   // Value of transmitted bit when tx_bit_valid=1

    // RX byte & bit stream
    output reg        rx_active,    // High from SYNC lock until EOP/error
    output reg        rx_bit_valid, // 1-cycle pulse per non-stuffed received bit (for CRC16)
    output reg        rx_bit_val,   // Value of received bit when rx_bit_valid=1
    output reg        rx_valid,     // 1-cycle pulse per received byte
    output reg  [7:0] rx_data,
    output reg        rx_eop,       // 1-cycle pulse on clean EOP
    output reg        rx_err        // 1-cycle pulse on bit-stuff or framing error
);

    // =========================================================================
    // 1. Input Synchronization & Line Decoding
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

    wire dp_s     = dp_sync[1];
    wire dm_s     = dm_sync[1];
    wire line_se0 = (~dp_s) & (~dm_s);
    wire line_se1 = dp_s & dm_s;
    wire line_j   = cfg_pol_fs ? (dp_s & ~dm_s) : (~dp_s & dm_s);
    wire line_k   = cfg_pol_fs ? (~dp_s & dm_s) : (dp_s & ~dm_s);

    assign line_state = {dp_s, dm_s};

    wire [1:0] drv_j   = cfg_pol_fs ? 2'b10 : 2'b01;
    wire [1:0] drv_k   = cfg_pol_fs ? 2'b01 : 2'b10;
    wire [1:0] drv_se0 = 2'b00;

    wire [4:0] bit_max = cfg_fs ? 5'd3 : 5'd31;

    // =========================================================================
    // 2. Transmitter (SYNC + Data + Bit-Stuff + EOP)
    // =========================================================================
    localparam [2:0]
        TX_IDLE  = 3'd0,
        TX_DATA  = 3'd1,
        TX_STUFF = 3'd2,
        TX_EOP0  = 3'd3,
        TX_EOP1  = 3'd4,
        TX_EOPJ  = 3'd5,
        TX_TURN  = 3'd6;

    reg [2:0] tx_st;
    reg [4:0] tx_clk_cnt;
    reg [2:0] tx_bit_idx;
    reg [7:0] tx_shift;
    reg [2:0] tx_ones;
    reg       tx_nrzi;
    reg       tx_no_eop_r;

    assign tx_busy      = (tx_st != TX_IDLE);
    wire   tx_tick      = (tx_clk_cnt == 5'd0);
    assign tx_bit_valid = (tx_st == TX_DATA) && tx_tick && (tx_ones != 3'd6);
    assign tx_bit_val   = tx_shift[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_st       <= TX_IDLE;
            tx_clk_cnt  <= 5'd0;
            tx_bit_idx  <= 3'd0;
            tx_shift    <= 8'h00;
            tx_ones     <= 3'd0;
            tx_nrzi     <= 1'b1;
            tx_no_eop_r <= 1'b0;
            tx_ready    <= 1'b0;
            usb_oe      <= 1'b0;
            usb_dp_o    <= 1'b0;
            usb_dm_o    <= 1'b0;
        end else begin
            tx_ready <= 1'b0;

            if (bus_reset) begin
                tx_st                <= TX_IDLE;
                usb_oe               <= 1'b1;
                {usb_dp_o, usb_dm_o} <= drv_se0;
            end else begin
                case (tx_st)
                    TX_IDLE: begin
                        usb_oe <= 1'b0;
                        if (tx_keepalive) begin
                            tx_st                <= TX_EOP1;
                            tx_clk_cnt           <= bit_max;
                            usb_oe               <= 1'b1;
                            {usb_dp_o, usb_dm_o} <= drv_se0;
                        end else if (tx_start) begin
                            tx_st                <= TX_DATA;
                            tx_shift             <= 8'b0100_0000;
                            tx_bit_idx           <= 3'd6;
                            tx_ones              <= 3'd0;
                            tx_nrzi              <= 1'b0;
                            tx_no_eop_r          <= tx_no_eop;
                            tx_clk_cnt           <= bit_max;
                            usb_oe               <= 1'b1;
                            {usb_dp_o, usb_dm_o} <= drv_k;
                        end
                    end

                    TX_DATA: begin
                        if (!tx_tick) begin
                            tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        end else begin
                            tx_clk_cnt <= bit_max;
                            if (tx_ones == 3'd6) begin
                                tx_nrzi              <= ~tx_nrzi;
                                {usb_dp_o, usb_dm_o} <= (~tx_nrzi) ? drv_j : drv_k;
                                tx_ones              <= 3'd0;
                            end else begin
                                if (tx_shift[0]) begin
                                    {usb_dp_o, usb_dm_o} <= tx_nrzi ? drv_j : drv_k;
                                    tx_ones              <= tx_ones + 3'd1;
                                end else begin
                                    tx_nrzi              <= ~tx_nrzi;
                                    {usb_dp_o, usb_dm_o} <= (~tx_nrzi) ? drv_j : drv_k;
                                    tx_ones              <= 3'd0;
                                end

                                if (tx_bit_idx == 3'd0) begin
                                    if (tx_valid) begin
                                        tx_shift   <= tx_data;
                                        tx_bit_idx <= 3'd7;
                                        tx_ready   <= 1'b1;
                                    end else if (tx_shift[0] && (tx_ones == 3'd5)) begin
                                        tx_st <= TX_STUFF;
                                    end else begin
                                        tx_st <= tx_no_eop_r ? TX_EOPJ : TX_EOP0;
                                    end
                                end else begin
                                    tx_shift   <= {1'b0, tx_shift[7:1]};
                                    tx_bit_idx <= tx_bit_idx - 3'd1;
                                end
                            end
                        end
                    end

                    TX_STUFF: begin
                        if (!tx_tick) tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        else begin
                            tx_clk_cnt           <= bit_max;
                            tx_nrzi              <= ~tx_nrzi;
                            {usb_dp_o, usb_dm_o} <= (~tx_nrzi) ? drv_j : drv_k;
                            tx_ones              <= 3'd0;
                            tx_st                <= tx_no_eop_r ? TX_EOPJ : TX_EOP0;
                        end
                    end

                    TX_EOP0: begin
                        if (!tx_tick) tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        else begin
                            tx_clk_cnt           <= bit_max;
                            {usb_dp_o, usb_dm_o} <= drv_se0;
                            tx_st                <= TX_EOP1;
                        end
                    end

                    TX_EOP1: begin
                        if (!tx_tick) tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        else begin
                            tx_clk_cnt           <= bit_max;
                            {usb_dp_o, usb_dm_o} <= drv_se0;
                            tx_st                <= TX_EOPJ;
                        end
                    end

                    TX_EOPJ: begin
                        if (!tx_tick) tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        else begin
                            tx_clk_cnt           <= bit_max;
                            {usb_dp_o, usb_dm_o} <= drv_j;
                            tx_st                <= TX_TURN;
                        end
                    end

                    TX_TURN: begin
                        if (!tx_tick) tx_clk_cnt <= tx_clk_cnt - 5'd1;
                        else begin
                            usb_oe <= 1'b0;
                            tx_st  <= TX_IDLE;
                        end
                    end

                    default: begin
                        tx_st  <= TX_IDLE;
                        usb_oe <= 1'b0;
                    end
                endcase
            end
        end
    end

    // =========================================================================
    // 3. Receiver (Edge-Resync DPLL + SYNC Lock + NRZI + Bit-Unstuff)
    // =========================================================================
    localparam [1:0]
        RX_IDLE = 2'd0,
        RX_SYNC = 2'd1,
        RX_DATA = 2'd2,
        RX_WAIT = 2'd3;

    reg [1:0] rx_st;
    reg [4:0] rx_phase;
    reg       rx_last_jk;
    reg       rx_nrzi_prev;
    reg [2:0] rx_sync_zeros;
    reg [2:0] rx_bit_cnt;
    reg [2:0] rx_ones;
    reg [7:0] rx_shift;
    reg [1:0] rx_blank;

    wire [4:0] rx_sample_pt = cfg_fs ? 5'd2 : 5'd16;
    wire       rx_is_jk     = line_j | line_k;
    wire       rx_cur_jk    = line_j;
    wire       rx_edge      = rx_is_jk && (rx_cur_jk != rx_last_jk);
    wire       rx_sample    = (rx_phase == rx_sample_pt);

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_st         <= RX_IDLE;
            rx_phase      <= 5'd0;
            rx_last_jk    <= 1'b1;
            rx_nrzi_prev  <= 1'b1;
            rx_sync_zeros <= 3'd0;
            rx_bit_cnt    <= 3'd0;
            rx_ones       <= 3'd0;
            rx_shift      <= 8'h00;
            rx_blank      <= 2'd0;
            rx_active     <= 1'b0;
            rx_bit_valid  <= 1'b0;
            rx_bit_val    <= 1'b0;
            rx_valid      <= 1'b0;
            rx_data       <= 8'h00;
            rx_eop        <= 1'b0;
            rx_err        <= 1'b0;
        end else begin
            rx_bit_valid <= 1'b0;
            rx_valid     <= 1'b0;
            rx_eop       <= 1'b0;
            rx_err       <= 1'b0;

            if (tx_busy || bus_reset) begin
                rx_blank   <= 2'd3;
                rx_st      <= RX_IDLE;
                rx_active  <= 1'b0;
                rx_last_jk <= 1'b1;
            end else if (rx_blank != 2'd0) begin
                rx_blank   <= rx_blank - 2'd1;
                rx_st      <= RX_IDLE;
                rx_active  <= 1'b0;
                rx_last_jk <= 1'b1;
            end else begin
                if (rx_edge) begin
                    rx_last_jk <= rx_cur_jk;
                    rx_phase   <= 5'd1;
                end else if (rx_phase == bit_max) begin
                    rx_phase <= 5'd0;
                end else begin
                    rx_phase <= rx_phase + 5'd1;
                end

                case (rx_st)
                    RX_IDLE: begin
                        rx_active <= 1'b0;
                        if (line_k) begin
                            rx_st         <= RX_SYNC;
                            rx_last_jk    <= 1'b0;
                            rx_nrzi_prev  <= 1'b1;
                            rx_phase      <= 5'd1;
                            rx_sync_zeros <= 3'd0;
                        end
                    end

                    RX_SYNC: begin
                        if (rx_sample) begin
                            if (line_se0 || line_se1) begin
                                rx_st <= RX_WAIT;
                            end else if (rx_cur_jk == rx_nrzi_prev) begin
                                if (!rx_cur_jk && (rx_sync_zeros >= 3'd2)) begin
                                    rx_st      <= RX_DATA;
                                    rx_active  <= 1'b1;
                                    rx_bit_cnt <= 3'd0;
                                    rx_ones    <= 3'd1;
                                end else begin
                                    rx_st <= RX_IDLE;
                                end
                            end else begin
                                rx_nrzi_prev <= rx_cur_jk;
                                if (rx_sync_zeros != 3'd7)
                                    rx_sync_zeros <= rx_sync_zeros + 3'd1;
                            end
                        end
                    end

                    RX_DATA: begin
                        if (rx_sample) begin
                            if (line_se0) begin
                                rx_active <= 1'b0;
                                rx_st     <= RX_WAIT;
                                if (rx_bit_cnt == 3'd0) rx_eop <= 1'b1;
                                else                    rx_err <= 1'b1;
                            end else if (line_se1) begin
                                rx_active <= 1'b0;
                                rx_err    <= 1'b1;
                                rx_st     <= RX_WAIT;
                            end else if (rx_cur_jk == rx_nrzi_prev) begin
                                if (rx_ones == 3'd6) begin
                                    rx_active <= 1'b0;
                                    rx_err    <= 1'b1;
                                    rx_st     <= RX_WAIT;
                                end else begin
                                    rx_ones      <= rx_ones + 3'd1;
                                    rx_bit_valid <= 1'b1;
                                    rx_bit_val   <= 1'b1;
                                    if (rx_bit_cnt == 3'd7) begin
                                        rx_data    <= {1'b1, rx_shift[7:1]};
                                        rx_valid   <= 1'b1;
                                        rx_bit_cnt <= 3'd0;
                                    end else begin
                                        rx_shift   <= {1'b1, rx_shift[7:1]};
                                        rx_bit_cnt <= rx_bit_cnt + 3'd1;
                                    end
                                end
                            end else begin
                                rx_nrzi_prev <= rx_cur_jk;
                                if (rx_ones == 3'd6) begin
                                    rx_ones <= 3'd0;
                                end else begin
                                    rx_ones      <= 3'd0;
                                    rx_bit_valid <= 1'b1;
                                    rx_bit_val   <= 1'b0;
                                    if (rx_bit_cnt == 3'd7) begin
                                        rx_data    <= {1'b0, rx_shift[7:1]};
                                        rx_valid   <= 1'b1;
                                        rx_bit_cnt <= 3'd0;
                                    end else begin
                                        rx_shift   <= {1'b0, rx_shift[7:1]};
                                        rx_bit_cnt <= rx_bit_cnt + 3'd1;
                                    end
                                end
                            end
                        end
                    end

                    RX_WAIT: begin
                        rx_active <= 1'b0;
                        if (line_j) begin
                            rx_last_jk <= 1'b1;
                            rx_st      <= RX_IDLE;
                        end
                    end
                endcase
            end
        end
    end

endmodule
`default_nettype wire
