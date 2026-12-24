// Prueba de botones y selector de la placa IBMETRO (EP2C5T144C8).
// Botones activos en bajo con pull-up externo de 4.7 kOhm. LED activos en bajo.
//   INICIO (67)  apretado -> LED CONTANDO (53)
//   FINAL  (64)  apretado -> LED ERROR (57)
//   RESET  (60)  apretado -> LED SIN CONTAR (59)
//   SELECTOR (70) en 0    -> LED MANUAL (63)
//   SELECTOR (70) en 1    -> LED AUTO (65)
module prueba_botones (
    input  wire clk50_i,
    input  wire btn_inicio_n,
    input  wire btn_final_n,
    input  wire btn_reset_n,
    input  wire sw_selector_i,
    output wire led_contando_n,
    output wire led_error_n,
    output wire led_sin_contar_n,
    output wire led_manual_n,
    output wire led_auto_n
);
    // Sincronizador de 2 FF para las 4 entradas asincronas
    reg [3:0] s1 = 4'b1111;
    reg [3:0] s2 = 4'b1111;
    always @(posedge clk50_i) begin
        s1 <= {sw_selector_i, btn_reset_n, btn_final_n, btn_inicio_n};
        s2 <= s1;
    end

    // LED encendido = salida en 0
    assign led_contando_n   = s2[0];      // inicio apretado (0) -> enciende
    assign led_error_n      = s2[1];      // final apretado
    assign led_sin_contar_n = s2[2];      // reset apretado
    assign led_manual_n     = s2[3];      // selector en 0 -> enciende MANUAL
    assign led_auto_n       = ~s2[3];     // selector en 1 -> enciende AUTO
endmodule
