// ============================================================================
// pll_sys: PLL del sistema, 50 MHz -> 100 MHz (altpll de Cyclone II).
// Puertos: clk50_i (oscilador de placa, pin 17), areset_i (reset asincrono
//          del PLL, activo alto), clk_o (100 MHz), locked_o (PLL enganchado).
// Latencia: no aplica (reloj). locked_o sube cuando el PLL se engancha.
// Con `SIMULACION definido no usa altpll: clk_o = clk50_i y
// locked_o = ~areset_i (el banco de prueba genera directamente 100 MHz).
// ============================================================================
`timescale 1 ps / 1 ps
module pll_sys (
    input  wire clk50_i,
    input  wire areset_i,
    output wire clk_o,
    output wire locked_o
);

`ifdef SIMULACION

    assign clk_o    = clk50_i;
    assign locked_o = ~areset_i;

`else

    wire [5:0] clk_bus;
    wire       locked_w;

    assign clk_o    = clk_bus[0];
    assign locked_o = locked_w;

    altpll altpll_component (
        .areset             (areset_i),
        .inclk              ({1'b0, clk50_i}),
        .locked             (locked_w),
        .clk                (clk_bus),
        .activeclock        (),
        .clkbad             (),
        .clkena             ({6{1'b1}}),
        .clkloss            (),
        .clkswitch          (1'b0),
        .configupdate       (1'b0),
        .enable0            (),
        .enable1            (),
        .extclk             (),
        .extclkena          ({4{1'b1}}),
        .fbin               (1'b1),
        .fbmimicbidir       (),
        .fbout              (),
        .fref               (),
        .icdrclk            (),
        .pfdena             (1'b1),
        .phasecounterselect ({4{1'b1}}),
        .phasedone          (),
        .phasestep          (1'b1),
        .phaseupdown        (1'b1),
        .pllena             (1'b1),
        .scanaclr           (1'b0),
        .scanclk            (1'b0),
        .scanclkena         (1'b1),
        .scandata           (1'b0),
        .scandataout        (),
        .scandone           (),
        .scanread           (1'b0),
        .scanwrite          (1'b0),
        .sclkout0           (),
        .sclkout1           (),
        .vcooverrange       (),
        .vcounderrange      ()
    );
    defparam
        altpll_component.clk0_divide_by          = 1,
        altpll_component.clk0_duty_cycle         = 50,
        altpll_component.clk0_multiply_by        = 2,
        altpll_component.clk0_phase_shift        = "0",
        altpll_component.compensate_clock        = "CLK0",
        altpll_component.gate_lock_signal        = "NO",
        altpll_component.inclk0_input_frequency  = 20000,
        altpll_component.intended_device_family  = "Cyclone II",
        altpll_component.invalid_lock_multiplier = 5,
        altpll_component.lpm_hint                = "CBX_MODULE_PREFIX=pll_sys",
        altpll_component.lpm_type                = "altpll",
        altpll_component.operation_mode          = "NORMAL",
        altpll_component.port_activeclock        = "PORT_UNUSED",
        altpll_component.port_areset             = "PORT_USED",
        altpll_component.port_clkbad0            = "PORT_UNUSED",
        altpll_component.port_clkbad1            = "PORT_UNUSED",
        altpll_component.port_clkloss            = "PORT_UNUSED",
        altpll_component.port_clkswitch          = "PORT_UNUSED",
        altpll_component.port_configupdate       = "PORT_UNUSED",
        altpll_component.port_fbin               = "PORT_UNUSED",
        altpll_component.port_inclk0             = "PORT_USED",
        altpll_component.port_inclk1             = "PORT_UNUSED",
        altpll_component.port_locked             = "PORT_USED",
        altpll_component.port_pfdena             = "PORT_UNUSED",
        altpll_component.port_phasecounterselect = "PORT_UNUSED",
        altpll_component.port_phasedone          = "PORT_UNUSED",
        altpll_component.port_phasestep          = "PORT_UNUSED",
        altpll_component.port_phaseupdown        = "PORT_UNUSED",
        altpll_component.port_pllena             = "PORT_UNUSED",
        altpll_component.port_scanaclr           = "PORT_UNUSED",
        altpll_component.port_scanclk            = "PORT_UNUSED",
        altpll_component.port_scanclkena         = "PORT_UNUSED",
        altpll_component.port_scandata           = "PORT_UNUSED",
        altpll_component.port_scandataout        = "PORT_UNUSED",
        altpll_component.port_scandone           = "PORT_UNUSED",
        altpll_component.port_scanread          = "PORT_UNUSED",
        altpll_component.port_scanwrite          = "PORT_UNUSED",
        altpll_component.port_clk0               = "PORT_USED",
        altpll_component.port_clk1               = "PORT_UNUSED",
        altpll_component.port_clk2               = "PORT_UNUSED",
        altpll_component.port_clk3               = "PORT_UNUSED",
        altpll_component.port_clk4               = "PORT_UNUSED",
        altpll_component.port_clk5               = "PORT_UNUSED",
        altpll_component.port_clkena0            = "PORT_UNUSED",
        altpll_component.port_clkena1            = "PORT_UNUSED",
        altpll_component.port_clkena2            = "PORT_UNUSED",
        altpll_component.port_clkena3            = "PORT_UNUSED",
        altpll_component.port_clkena4            = "PORT_UNUSED",
        altpll_component.port_clkena5            = "PORT_UNUSED",
        altpll_component.port_extclk0            = "PORT_UNUSED",
        altpll_component.port_extclk1            = "PORT_UNUSED",
        altpll_component.port_extclk2            = "PORT_UNUSED",
        altpll_component.port_extclk3            = "PORT_UNUSED",
        altpll_component.valid_lock_multiplier   = 1;

`endif

endmodule
