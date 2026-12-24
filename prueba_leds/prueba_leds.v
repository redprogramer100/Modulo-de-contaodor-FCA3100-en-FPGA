// Prueba de LED de la placa IBMETRO (EP2C5T144C8), independiente del contador.
// Reloj de 50 MHz (pin 17). LED activos en bajo.
// Secuencia de 10 pasos de 250 ms: pasos 0..4 enciende un LED por vez
// (CONTANDO, ERROR, SIN CONTAR, MANUAL, AUTO); pasos 5..9 todos parpadean.
module prueba_leds (
    input  wire clk50_i,
    output wire led_contando_n,
    output wire led_error_n,
    output wire led_sin_contar_n,
    output wire led_manual_n,
    output wire led_auto_n
);
    localparam integer PASO = 12_500_000;   // 250 ms a 50 MHz

    reg [23:0] div  = 24'd0;
    reg [3:0]  paso = 4'd0;
    reg [4:0]  led  = 5'b00000;              // 1 = encendido

    always @(posedge clk50_i) begin
        if (div == PASO - 1) begin
            div  <= 24'd0;
            paso <= (paso == 4'd9) ? 4'd0 : paso + 4'd1;
        end else begin
            div <= div + 24'd1;
        end

        if (paso < 4'd5)
            led <= 5'b00001 << paso;
        else
            led <= paso[0] ? 5'b00000 : 5'b11111;
    end

    assign led_contando_n   = ~led[0];
    assign led_error_n      = ~led[1];
    assign led_sin_contar_n = ~led[2];
    assign led_manual_n     = ~led[3];
    assign led_auto_n       = ~led[4];
endmodule
