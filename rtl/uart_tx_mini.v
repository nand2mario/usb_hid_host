// uart_tx_mini.v : Tiny TX-only 8N1 debug UART (instantiated only when ENABLE_UART_DBG=1)

`default_nettype none

module uart_tx_mini #(
    parameter integer CLK_FREQ  = 48_000_000,
    parameter integer BAUD_RATE = 115_200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] tx_data,
    input  wire       tx_valid,
    output wire       tx_busy,
    output reg        uart_tx
);
    localparam integer DIV = CLK_FREQ / BAUD_RATE;
    localparam integer DIV_W = $clog2(DIV + 1);

    reg [DIV_W-1:0] cnt;
    reg [3:0]       bits;
    reg [8:0]       shift;

    assign tx_busy = (bits != 4'd0);

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt     <= {DIV_W{1'b0}};
            bits    <= 4'd0;
            shift   <= 9'h1FF;
            uart_tx <= 1'b1;
        end else if (bits == 4'd0) begin
            uart_tx <= 1'b1;
            if (tx_valid) begin
                shift   <= {1'b1, tx_data};
                uart_tx <= 1'b0; // start bit
                bits    <= 4'd10;
                cnt     <= DIV - 1;
            end
        end else if (cnt == 0) begin
            cnt     <= DIV - 1;
            uart_tx <= shift[0];
            shift   <= {1'b1, shift[8:1]};
            bits    <= bits - 4'd1;
        end else begin
            cnt <= cnt - 1'b1;
        end
    end

endmodule
`default_nettype wire
