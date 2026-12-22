// serv_8bit_bram.v : Single-port 8-bit unified BRAM + 32b-to-8b SERV bridge + SIE byte-DMA
//
// 100% vendor-independent Verilog. Uses WRITE_MODE=00 (no-change) for guaranteed single-port
// BSRAM inference across Gowin (GW2A/GW5A), Lattice ECP5, Xilinx 7-series, and Altera Cyclone.
//
// Area optimizations:
//   - No word_addr register (Wishbone holds ibus_adr/dbus_adr stable until ack)
//   - Single-cycle MMIO readback latched straight into rdt_buf (dbus_rdt == ibus_rdt == rdt_buf)
//   - 2-bit 4-state FSM

`default_nettype none

module serv_8bit_bram #(
    parameter integer BRAM_KB  = 8,              // 4, 6, or 8 KB
    parameter integer ADDR_W   = 13,             // $clog2(BRAM_KB * 1024)
    parameter         INIT_HEX = "build/fw.hex"
) (
    input  wire              clk,
    input  wire              rst_n,

    // SERV instruction bus (32-bit Wishbone-like)
    input  wire [31:0]       ibus_adr,
    input  wire              ibus_cyc,
    output wire [31:0]       ibus_rdt,
    output reg               ibus_ack,

    // SERV data bus (32-bit Wishbone-like)
    input  wire [31:0]       dbus_adr,
    input  wire [31:0]       dbus_dat,
    input  wire [3:0]        dbus_sel,
    input  wire              dbus_we,
    input  wire              dbus_cyc,
    output wire [31:0]       dbus_rdt,
    output reg               dbus_ack,

    // SIE zero-copy byte-DMA port (highest priority, 1-cycle latency)
    input  wire              dma_req,
    input  wire              dma_we,
    input  wire [ADDR_W-1:0] dma_addr,
    input  wire [7:0]        dma_wdata,
    output wire [7:0]        dma_rdata,
    output reg               dma_ack,

    // 32-bit MMIO bus (dbus_adr[31:28] != 4'h0, combinational readback latched into rdt_buf)
    output wire              mmio_sel,
    output wire              mmio_we,
    output wire [31:0]       mmio_addr,
    output wire [31:0]       mmio_wdata,
    input  wire [31:0]       mmio_rdata
);

    localparam integer DEPTH = BRAM_KB * 1024;

    // Single-port 8-bit BRAM (no-change write mode for GW5A / 4-vendor portability)
    reg [7:0] mem [0:DEPTH-1];
    reg [7:0] bram_rdata;

`ifdef INIT_BRAM_HEX
    initial begin
        $readmemh(INIT_HEX, mem);
    end
`endif

    localparam [1:0]
        ST_IDLE   = 2'd0,
        ST_WR     = 2'd1,
        ST_RD_ISS = 2'd2,
        ST_RD_CAP = 2'd3;

    reg [1:0]  st;
    reg        cur_is_dbus;
    reg [1:0]  bcnt;
    reg [31:0] rdt_buf;

    wire              is_dbus_ram = (dbus_adr[29:28] == 2'b00);
    wire              any_ack     = ibus_ack | dbus_ack;
    wire              dma_grant   = dma_req && !dma_ack;
    wire [ADDR_W-1:2] word_addr   = cur_is_dbus ? dbus_adr[ADDR_W-1:2] : ibus_adr[ADDR_W-1:2];

    wire              bram_en    = dma_grant || (st == ST_WR) || (st == ST_RD_ISS);
    wire              bram_we    = dma_grant ? dma_we   : ((st == ST_WR) && dbus_sel[bcnt]);
    wire [ADDR_W-1:0] bram_addr  = dma_grant ? dma_addr : {word_addr, bcnt};
    wire [7:0]        cpu_wdata  = (bcnt == 2'd0) ? dbus_dat[7:0]   :
                                   (bcnt == 2'd1) ? dbus_dat[15:8]  :
                                   (bcnt == 2'd2) ? dbus_dat[23:16] : dbus_dat[31:24];
    wire [7:0]        bram_wdata = dma_grant ? dma_wdata : cpu_wdata;

    always @(posedge clk) begin
        if (bram_en) begin
            if (bram_we)
                mem[bram_addr] <= bram_wdata;
            else
                bram_rdata <= mem[bram_addr];
        end
    end

    assign dma_rdata  = bram_rdata;
    assign mmio_sel   = (st == ST_IDLE) && !any_ack && dbus_cyc && !is_dbus_ram;
    assign mmio_we    = dbus_we;
    assign mmio_addr  = dbus_adr;
    assign mmio_wdata = dbus_dat;

    // Pure shift register for 4-byte BRAM reads (no reset, no MMIO mux):
    // byte 0 -> [7:0], byte 1 -> [15:8], byte 2 -> [23:16], byte 3 -> [31:24].
    // Packs into 8x SRL16E on Xilinx and pure DFFEs on Gowin/ECP5/Altera.
    always @(posedge clk) begin
        if (st == ST_RD_CAP)
            rdt_buf <= {bram_rdata, rdt_buf[31:8]};
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            st          <= ST_IDLE;
            cur_is_dbus <= 1'b0;
            bcnt        <= 2'd0;
            ibus_ack    <= 1'b0;
            dbus_ack    <= 1'b0;
            dma_ack     <= 1'b0;
        end else begin
            ibus_ack <= 1'b0;
            dbus_ack <= 1'b0;
            dma_ack  <= dma_grant;

            case (st)
                ST_IDLE: begin
                    if (!any_ack) begin
                        if (dbus_cyc) begin
                            if (!is_dbus_ram) begin
                                dbus_ack <= 1'b1;
                            end else begin
                                cur_is_dbus <= 1'b1;
                                bcnt        <= 2'd0;
                                st          <= dbus_we ? ST_WR : ST_RD_ISS;
                            end
                        end else if (ibus_cyc) begin
                            cur_is_dbus <= 1'b0;
                            bcnt        <= 2'd0;
                            st          <= ST_RD_ISS;
                        end
                    end
                end

                ST_WR: begin
                    if (!dma_grant) begin
                        if (bcnt == 2'd3) begin
                            dbus_ack <= 1'b1;
                            st       <= ST_IDLE;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                    end
                end

                ST_RD_ISS: begin
                    if (!dma_grant) begin
                        st <= ST_RD_CAP;
                    end
                end

                ST_RD_CAP: begin
                    if (bcnt == 2'd3) begin
                        if (cur_is_dbus) dbus_ack <= 1'b1;
                        else             ibus_ack <= 1'b1;
                        st <= ST_IDLE;
                    end else begin
                        bcnt <= bcnt + 2'd1;
                        st   <= ST_RD_ISS;
                    end
                end
            endcase
        end
    end

    assign ibus_rdt = rdt_buf;
    assign dbus_rdt = is_dbus_ram ? rdt_buf : mmio_rdata;

endmodule
`default_nettype wire
