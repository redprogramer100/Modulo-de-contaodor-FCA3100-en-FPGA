// ============================================================================
// contador_top: nivel superior del contador de pulsos IBMETRO
// (EP2C5T144C8). Nombres de puertos segun la sec. 4 de la especificacion.
//   pll_sys (50 -> 100 MHz) -> reset_sys -> nucleo_medicion,
//   interprete_uart, leds_estado.
// RX: AND de la linea de la PC (FT232) y la del ESP32 (reposo en 1).
// TX: la misma salida va a la PC y al ESP32.
// LCD (sec. 11.9): lcd_estado por I2C en colector abierto (USAR_LCD = 1); con
// USAR_LCD = 0 los pines 44 y 47 quedan en alta impedancia.
//   snap = snap de la UART | lcd_snap. El puerto de lectura del nucleo lo usa la
//   UART con ocupado = 1 y el LCD con ocupado = 0; el selector del mux se
//   registra (1 ciclo): la UART no pone direccion hasta varios ciclos despues de
//   que sube ocupado, y el LCD descarta su lectura si ocupado vale 1 en
//   cualquier ciclo desde su snap hasta la captura.
// CLK_HZ se propaga a todos los modulos (en simulacion se reduce para acortar
// los tiempos de ms). CLK_HZ debe ser una potencia de 10 entre 10 Hz y
// 1 GHz: de el salen los parametros del interprete
//   T_MUL10 = log10(1e9 / CLK_HZ)    (T[ns] = t * 10^T_MUL10; 100 MHz: 1)
//   F_MUL10 = log10(CLK_HZ * 1000)   (f[mHz] = N * 10^F_MUL10 / M; 100 MHz: 11)
// Si no es potencia de 10, la elaboracion falla en g_clk_no_pot10 (modulo
// inexistente ERROR_CLK_HZ_NO_ES_POTENCIA_DE_10).
// Latencia: la de cada submodulo (ver sus encabezados).
// ============================================================================
module contador_top #(
    parameter CLK_HZ           = 100_000_000,
    parameter NUM_CH           = 4,
    parameter BAUD             = 115200,
    parameter SEL_MANUAL_NIVEL = 0,
    parameter DEB_MS           = 20,
    parameter LARGO_MS         = 2000,
    parameter LAMP_MS          = 300,
    // LED AUTO (pin 65): el pin 65 de la placa mostro dano (2026-12-22).
    // 0 = pin en alta impedancia (no se usa); 1 = LED activo (simulacion).
    parameter USAR_LED_AUTO    = 0,
    // ESP32 (pines 28 y 31): descartado por ahora (2026-12-22).
    // 0 = RX solo de la PC y TX al ESP32 en alta impedancia; 1 = RX = PC AND ESP32.
    parameter USAR_ESP32       = 0,
    // LCD 1602 por I2C (pines 44 y 47). 0 = pines en alta impedancia.
    parameter USAR_LCD         = 1,
    parameter [6:0] LCD_ADDR   = 7'h27
) (
    input  wire        clk50_i,
    input  wire [11:0] in_i,
    input  wire        uart_rx_pc_i,
    output wire        uart_tx_pc_o,
    output wire        uart_tx_esp_o,
    input  wire        uart_rx_esp_i,
    output wire        led_contando_n,
    output wire        led_error_n,
    output wire        led_sin_contar_n,
    output wire        led_manual_n,
    output wire        led_auto_n,
    input  wire        sw_selector_i,
    input  wire        btn_inicio_n,
    input  wire        btn_final_n,
    input  wire        btn_reset_n,
    inout  wire        lcd_sda_io,
    inout  wire        lcd_scl_io
);

    // ------------------------------------------- escalas segun CLK_HZ
    // log10 de CLK_HZ si es potencia de 10 (10^1..10^9); -1 si no lo es
    function integer log10_exacto;
        input integer v;
        integer p, e;
        begin
            log10_exacto = -1;
            p = 10;
            for (e = 1; e <= 9; e = e + 1) begin
                if (v == p) log10_exacto = e;
                p = p * 10;
            end
        end
    endfunction

    localparam integer CLK_LOG10 = log10_exacto(CLK_HZ);
    localparam integer T_MUL10   = 9 - CLK_LOG10;
    localparam integer F_MUL10   = CLK_LOG10 + 3;

    generate
        if (CLK_LOG10 < 0) begin : g_clk_no_pot10
            ERROR_CLK_HZ_NO_ES_POTENCIA_DE_10 u_error_clk_hz ();
        end
    endgenerate

    // ------------------------------------------------------- reloj y reset
    wire clk, locked, rst;

    pll_sys u_pll (
        .clk50_i(clk50_i), .areset_i(1'b0),
        .clk_o(clk), .locked_o(locked)
    );

    reset_sys #(.CLK_HZ(CLK_HZ), .LARGO_MS(LARGO_MS), .DEB_MS(DEB_MS)) u_rst (
        .clk(clk), .locked_i(locked), .btn_reset_n(btn_reset_n), .rst_o(rst)
    );

    // ------------------------------------------------------------ senales
    wire         cmd_start, cmd_gate, cmd_stop, cmd_clr;
    wire [7:0]   cmd_mask;
    wire [31:0]  gate_ms, gate_dly_ms, warn_ms, freq_gate_ms, man_gate_ms;
    wire [31:0]  cfg_src;
    wire [15:0]  cfg_edge;
    wire [63:0]  cfg_filt;
    wire         snap, alm_clr;
    wire         snap_uart, lcd_snap, ocupado;

    wire [1:0]   estado;
    wire         modo_manual;
    wire [7:0]   mask_activa;
    wire [2:0]   rd_canal, rd_canal_u, rd_canal_l;
    wire [1:0]   rd_campo, rd_campo_u, rd_campo_l;
    wire [39:0]  rd_dato;
    wire [47:0]  t_snap, t_fin;
    wire [31:0]  rest_ms_snap;
    wire [7:0]   frq_ok;
    wire         evt_fin, evt_warn, evt_modo;
    wire [7:0]   alm_nucleo, alm_uart;
    wire         actividad, err_cmd;
    wire         tick_1ms;

    wire [7:0]   alm_total = alm_nucleo | alm_uart;

    // ------------------------------------------------------------- nucleo
    nucleo_medicion #(
        .CLK_HZ(CLK_HZ), .NUM_CH(NUM_CH), .SEL_MANUAL_NIVEL(SEL_MANUAL_NIVEL),
        .DEB_MS(DEB_MS), .LARGO_MS(LARGO_MS), .RD_LAT(2)
    ) u_nucleo (
        .clk(clk), .rst(rst), .pll_locked(locked),
        .in_i(in_i),
        .sw_selector_i(sw_selector_i), .btn_inicio_n(btn_inicio_n),
        .btn_final_n(btn_final_n), .btn_reset_n(btn_reset_n),
        .cmd_start(cmd_start), .cmd_gate(cmd_gate), .cmd_stop(cmd_stop),
        .cmd_clr(cmd_clr), .cmd_mask(cmd_mask),
        .gate_ms(gate_ms), .gate_dly_ms(gate_dly_ms), .warn_ms(warn_ms),
        .freq_gate_ms(freq_gate_ms), .man_gate_ms(man_gate_ms),
        .cfg_src(cfg_src), .cfg_edge(cfg_edge), .cfg_filt(cfg_filt),
        .snap(snap), .alm_clr(alm_clr),
        .estado(estado), .modo_manual(modo_manual), .mask_activa(mask_activa),
        .rd_canal(rd_canal), .rd_campo(rd_campo), .rd_dato(rd_dato),
        .t_snap(t_snap), .t_fin(t_fin),
        .rest_ms_snap(rest_ms_snap),
        .frq_ok(frq_ok),
        .evt_fin(evt_fin), .evt_warn(evt_warn), .evt_modo(evt_modo),
        .alm_nucleo(alm_nucleo), .tick_1ms_o(tick_1ms)
    );

    // --------------------------------------------------------------- UART
    wire rx = USAR_ESP32 ? (uart_rx_pc_i & uart_rx_esp_i) : uart_rx_pc_i;
    wire tx;
    assign uart_tx_pc_o  = tx;
    assign uart_tx_esp_o = USAR_ESP32 ? tx : 1'bz;

    interprete_uart #(
        .CLK_HZ(CLK_HZ), .BAUD(BAUD), .NUM_CH(NUM_CH),
        .T_MUL10(T_MUL10), .T_DIV(1), .F_MUL10(F_MUL10)
    ) u_uart (
        .clk(clk), .rst(rst), .rx_i(rx), .tx_o(tx),
        .cmd_start(cmd_start), .cmd_gate(cmd_gate), .cmd_stop(cmd_stop),
        .cmd_clr(cmd_clr), .cmd_mask(cmd_mask),
        .gate_ms(gate_ms), .gate_dly_ms(gate_dly_ms), .warn_ms(warn_ms),
        .freq_gate_ms(freq_gate_ms), .man_gate_ms(man_gate_ms),
        .cfg_src(cfg_src), .cfg_edge(cfg_edge), .cfg_filt(cfg_filt),
        .snap(snap_uart), .alm_clr(alm_clr),
        .estado(estado), .modo_manual(modo_manual), .mask_activa(mask_activa),
        .rd_canal(rd_canal_u), .rd_campo(rd_campo_u), .rd_dato(rd_dato),
        .t_snap(t_snap), .t_fin(t_fin),
        .rest_ms_snap(rest_ms_snap),
        .frq_ok(frq_ok),
        .evt_fin(evt_fin), .evt_warn(evt_warn), .evt_modo(evt_modo),
        .alm_in(alm_total),
        .alm_uart(alm_uart), .actividad(actividad), .err_cmd(err_cmd),
        .ocupado(ocupado)
    );

    // ---------------------------------------------------------------- LCD
    generate
        if (USAR_LCD != 0) begin : g_lcd
            wire scl_low, sda_low;
            reg  sel_uart;               // selector registrado del puerto de lectura
            always @(posedge clk) sel_uart <= ocupado;

            lcd_estado #(
                .CLK_HZ(CLK_HZ), .NUM_CH(NUM_CH), .RD_LAT(2), .LCD_ADDR(LCD_ADDR)
            ) u_lcd (
                .clk(clk), .rst(rst), .tick_1ms(tick_1ms), .ocupado(ocupado),
                .estado(estado), .modo_manual(modo_manual), .mask_activa(mask_activa),
                .t_snap(t_snap), .rd_dato(rd_dato),
                .lcd_snap(lcd_snap), .rd_canal(rd_canal_l), .rd_campo(rd_campo_l),
                .sda_i(lcd_sda_io), .scl_low(scl_low), .sda_low(sda_low),
                .lcd_ok()
            );

            assign snap       = snap_uart | lcd_snap;
            assign rd_canal   = sel_uart ? rd_canal_u : rd_canal_l;
            assign rd_campo   = sel_uart ? rd_campo_u : rd_campo_l;
            assign lcd_scl_io = scl_low ? 1'b0 : 1'bz;
            assign lcd_sda_io = sda_low ? 1'b0 : 1'bz;
        end else begin : g_sin_lcd
            assign lcd_snap   = 1'b0;
            assign rd_canal_l = 3'd0;
            assign rd_campo_l = 2'd0;
            assign snap       = snap_uart;
            assign rd_canal   = rd_canal_u;
            assign rd_campo   = rd_campo_u;
            assign lcd_scl_io = 1'bz;
            assign lcd_sda_io = 1'bz;
        end
    endgenerate

    // ---------------------------------------------------------------- LED
    wire led_auto_int;
    leds_estado #(.LAMP_MS(LAMP_MS)) u_leds (
        .clk(clk), .rst(rst), .tick_1ms(tick_1ms),
        .estado(estado), .modo_manual(modo_manual),
        .alarma(|alm_total), .err_cmd(err_cmd), .actividad(actividad),
        .led_contando_n(led_contando_n), .led_error_n(led_error_n),
        .led_sin_contar_n(led_sin_contar_n), .led_manual_n(led_manual_n),
        .led_auto_n(led_auto_int)
    );

    assign led_auto_n = USAR_LED_AUTO ? led_auto_int : 1'bz;

endmodule
