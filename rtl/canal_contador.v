// ============================================================================
// canal_contador: contador de pulsos de W bits con registro sombra (snap).
// El valor final no se guarda aqui: al cerrar la compuerta el contador queda
// quieto y nucleo_medicion lo copia (cnt) a la RAM de valores finales.
// Puertos: pulso (1 ciclo, de entrada_canal); en (compuerta abierta y canal
//          en la mascara); clr (borra el contador: armar/abrir/CLR/rst);
//          snap (copia cnt a cnt_snap); cnt; ovf: desborde (registrado).
// Latencia: pulso en el ciclo k -> cnt actualizado tras el flanco k.
//   snap en el ciclo k copia el valor de cnt al inicio del ciclo k (todos
//   los canales en el mismo flanco).
// Area: el bit de acarreo se guarda en un registro (ovf) y cnt_snap no tiene
//   reset, para que cada bit quepa en un LE.
// ============================================================================
module canal_contador #(
    parameter W = 40
) (
    input  wire         clk,
    input  wire         clr,
    input  wire         pulso,
    input  wire         en,
    input  wire         snap,
    output reg  [W-1:0] cnt,
    output reg  [W-1:0] cnt_snap,
    output reg          ovf
);

    always @(posedge clk) begin
        if (clr)
            {ovf, cnt} <= {(W+1){1'b0}};
        else if (en & pulso)
            {ovf, cnt} <= {1'b0, cnt} + {{W{1'b0}}, 1'b1};
        else
            ovf <= 1'b0;
    end

    always @(posedge clk) begin
        if (snap)
            cnt_snap <= cnt;
    end

endmodule
