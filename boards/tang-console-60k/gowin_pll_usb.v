// gowin_pll_usb.v : GW5AT-60B PLLA generating exact 48.000 MHz USB clock from 50 MHz crystal
//   FCLKIN    = 50.000 MHz
//   IDIV_SEL  = 1   -> PFD = 50.000 MHz
//   FBDIV_SEL = 1
//   MDIV_SEL  = 24  -> VCO = 1200.000 MHz (range 800..1600 MHz)
//   ODIV0_SEL = 25  -> CLKOUT0 = 48.000 MHz (0 ppm error)

module gowin_pll_usb (
    input  wire clkin,
    input  wire reset,
    output wire clk_48m,
    output wire lock
);

wire clkout1, clkout2, clkout3, clkout4, clkout5, clkout6, clkfbout;
wire [7:0] mdrdo;
wire gw_gnd = 1'b0;

PLLA PLLA_inst (
    .LOCK         (lock),
    .CLKOUT0      (clk_48m),
    .CLKOUT1      (clkout1),
    .CLKOUT2      (clkout2),
    .CLKOUT3      (clkout3),
    .CLKOUT4      (clkout4),
    .CLKOUT5      (clkout5),
    .CLKOUT6      (clkout6),
    .CLKFBOUT     (clkfbout),
    .MDRDO        (mdrdo),
    .CLKIN        (clkin),
    .CLKFB        (gw_gnd),
    .RESET        (reset),
    .PLLPWD       (gw_gnd),
    .RESET_I      (gw_gnd),
    .RESET_O      (gw_gnd),
    .PSSEL        (3'b0),
    .PSDIR        (gw_gnd),
    .PSPULSE      (gw_gnd),
    .SSCPOL       (gw_gnd),
    .SSCON        (gw_gnd),
    .SSCMDSEL     (7'b0),
    .SSCMDSEL_FRAC(3'b0),
    .MDCLK        (gw_gnd),
    .MDOPC        (2'b0),
    .MDAINC       (gw_gnd),
    .MDWDI        (8'b0)
);

defparam PLLA_inst.FCLKIN         = "50";
defparam PLLA_inst.IDIV_SEL       = 1;
defparam PLLA_inst.FBDIV_SEL      = 1;
defparam PLLA_inst.MDIV_SEL       = 24;
defparam PLLA_inst.MDIV_FRAC_SEL  = 0;
defparam PLLA_inst.ODIV0_SEL      = 25;
defparam PLLA_inst.ODIV0_FRAC_SEL = 0;
defparam PLLA_inst.ODIV1_SEL      = 8;
defparam PLLA_inst.ODIV2_SEL      = 8;
defparam PLLA_inst.ODIV3_SEL      = 8;
defparam PLLA_inst.ODIV4_SEL      = 8;
defparam PLLA_inst.ODIV5_SEL      = 8;
defparam PLLA_inst.ODIV6_SEL      = 8;
defparam PLLA_inst.CLKOUT0_EN     = "TRUE";
defparam PLLA_inst.CLKOUT1_EN     = "FALSE";
defparam PLLA_inst.CLKOUT2_EN     = "FALSE";
defparam PLLA_inst.CLKOUT3_EN     = "FALSE";
defparam PLLA_inst.CLKOUT4_EN     = "FALSE";
defparam PLLA_inst.CLKOUT5_EN     = "FALSE";
defparam PLLA_inst.CLKOUT6_EN     = "FALSE";
defparam PLLA_inst.CLKFB_SEL      = "INTERNAL";
defparam PLLA_inst.CLKOUT0_DT_DIR = 1'b1;
defparam PLLA_inst.CLKOUT1_DT_DIR = 1'b1;
defparam PLLA_inst.CLKOUT2_DT_DIR = 1'b1;
defparam PLLA_inst.CLKOUT3_DT_DIR = 1'b1;
defparam PLLA_inst.CLKOUT0_DT_STEP = 0;
defparam PLLA_inst.CLKOUT1_DT_STEP = 0;
defparam PLLA_inst.CLKOUT2_DT_STEP = 0;
defparam PLLA_inst.CLKOUT3_DT_STEP = 0;
defparam PLLA_inst.CLK0_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK0_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK1_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK1_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK2_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK2_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK3_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK3_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK4_IN_SEL    = 2'b00;
defparam PLLA_inst.CLK4_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK5_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK5_OUT_SEL   = 1'b0;
defparam PLLA_inst.CLK6_IN_SEL    = 1'b0;
defparam PLLA_inst.CLK6_OUT_SEL   = 1'b0;
defparam PLLA_inst.DYN_DPA_EN     = "FALSE";
defparam PLLA_inst.CLKOUT0_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT0_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT1_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT1_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT2_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT2_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT3_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT3_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT4_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT4_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT5_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT5_PE_FINE   = 0;
defparam PLLA_inst.CLKOUT6_PE_COARSE = 0;
defparam PLLA_inst.CLKOUT6_PE_FINE   = 0;
defparam PLLA_inst.DYN_PE0_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE1_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE2_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE3_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE4_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE5_SEL    = "FALSE";
defparam PLLA_inst.DYN_PE6_SEL    = "FALSE";
defparam PLLA_inst.DE0_EN         = "FALSE";
defparam PLLA_inst.DE1_EN         = "FALSE";
defparam PLLA_inst.DE2_EN         = "FALSE";
defparam PLLA_inst.DE3_EN         = "FALSE";
defparam PLLA_inst.DE4_EN         = "FALSE";
defparam PLLA_inst.DE5_EN         = "FALSE";
defparam PLLA_inst.DE6_EN         = "FALSE";
defparam PLLA_inst.RESET_I_EN     = "FALSE";
defparam PLLA_inst.RESET_O_EN     = "FALSE";
defparam PLLA_inst.LPF_CAP        = 2'b00;
defparam PLLA_inst.SSC_EN         = "FALSE";

endmodule
