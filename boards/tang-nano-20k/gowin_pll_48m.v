// gowin_pll_48m.v : Tang Nano 20K (GW2AR-18) rPLL generating exact 48.000 MHz from 27 MHz
// 27 MHz / 9 * 16 = 48.000 MHz (PFD = 3 MHz, VCO = 48 * 16 = 768 MHz)

module gowin_pll_48m (
    output wire clkout,
    output wire lock,
    input  wire reset,
    input  wire clkin
);

wire clkoutp_o;
wire clkoutd_o;
wire clkoutd3_o;
wire gw_gnd = 1'b0;

rPLL rpll_inst (
    .CLKOUT   (clkout),
    .LOCK     (lock),
    .CLKOUTP  (clkoutp_o),
    .CLKOUTD  (clkoutd_o),
    .CLKOUTD3 (clkoutd3_o),
    .RESET    (reset),
    .RESET_P  (gw_gnd),
    .CLKIN    (clkin),
    .CLKFB    (gw_gnd),
    .FBDSEL   (6'b0),
    .IDSEL    (6'b0),
    .ODSEL    (6'b0),
    .PSDA     (4'b0),
    .DUTYDA   (4'b0),
    .FDLY     (4'b0)
);

defparam rpll_inst.FCLKIN         = "27";
defparam rpll_inst.IDIV_SEL       = 8;      // div 9  -> 3.000 MHz
defparam rpll_inst.FBDIV_SEL      = 15;     // mul 16 -> 48.000 MHz
defparam rpll_inst.ODIV_SEL       = 16;     // VCO = 768 MHz (400..1200 MHz)
defparam rpll_inst.DYN_IDIV_SEL   = "false";
defparam rpll_inst.DYN_FBDIV_SEL  = "false";
defparam rpll_inst.DYN_ODIV_SEL   = "false";
defparam rpll_inst.PSDA_SEL       = "0000";
defparam rpll_inst.DYN_DA_EN      = "false";
defparam rpll_inst.DUTYDA_SEL     = "1000";
defparam rpll_inst.CLKOUT_FT_DIR  = 1'b1;
defparam rpll_inst.CLKOUTP_FT_DIR = 1'b1;
defparam rpll_inst.CLKOUT_DLY_STEP  = 0;
defparam rpll_inst.CLKOUTP_DLY_STEP = 0;
defparam rpll_inst.CLKFB_SEL      = "internal";
defparam rpll_inst.CLKOUT_BYPASS  = "false";
defparam rpll_inst.CLKOUTP_BYPASS = "false";
defparam rpll_inst.CLKOUTD_BYPASS = "false";
defparam rpll_inst.DYN_SDIV_SEL   = 2;
defparam rpll_inst.CLKOUTD_SRC    = "CLKOUT";
defparam rpll_inst.CLKOUTD3_SRC   = "CLKOUT";
defparam rpll_inst.DEVICE         = "GW2AR-18";

endmodule
