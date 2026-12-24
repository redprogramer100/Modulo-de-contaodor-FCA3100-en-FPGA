// ============================================================================
// entrada_canal: acondicionamiento digital de un canal.
//   mux 12:1 (cfg_src) -> sincronizador 2FF -> filtro de N muestras iguales
//   (cfg_filt, 0 = sin filtro) -> detector de flanco (cfg_edge) -> pulso.
// Puertos: in_i[11:0] entradas fisicas asincronas; cfg_src indice 0..11
//          (12..15 dan 0); cfg_edge 01 subida, 10 bajada, 11 ambos,
//          00 apagado; cfg_filt N en ciclos de reloj; pulso: 1 ciclo por
//          flanco valido.
// Latencia sin filtro: la entrada cambia antes del flanco de reloj 1, s2
//   cambia tras el flanco 2, pulso (registrado) vale 1 tras el flanco 3 y el
//   contador suma en el flanco 4. Con filtro N: N ciclos mas. Igual en todos
//   los canales, asi que no afecta a la coherencia.
// Filtro: contador descendente que se recarga con cfg_filt mientras la
//   entrada coincide con el nivel filtrado; el nivel cambia cuando la entrada
//   lleva cfg_filt muestras seguidas distintas.
// ============================================================================
module entrada_canal (
    input  wire        clk,
    input  wire        rst,
    input  wire [11:0] in_i,
    input  wire [3:0]  cfg_src,
    input  wire [1:0]  cfg_edge,
    input  wire [7:0]  cfg_filt,
    output reg         pulso,
    output wire        nivel
);

    // mux de fuente (antes del sincronizador: un solo par de FF por canal)
    wire [15:0] in_ext = {4'b0000, in_i};
    wire        crudo  = in_ext[cfg_src];

    // sincronizador de 2 flip-flops
    reg s1 /* synthesis preserve */;
    reg s2 /* synthesis preserve */;
    always @(posedge clk) begin
        s1 <= crudo;
        s2 <= s1;
    end

    // configuracion estatica: la comparacion se registra (camino critico)
    reg sin_filtro;
    always @(posedge clk) sin_filtro <= (cfg_filt == 8'd0);

    reg [7:0] fcnt;
    reg       lvl_f;
    wire      fin_f = (fcnt == 8'd1);
    always @(posedge clk) begin
        if (rst || sin_filtro || s2 == lvl_f || fin_f)
            fcnt <= cfg_filt;
        else
            fcnt <= fcnt - 8'd1;
    end
    always @(posedge clk) begin
        if (rst || sin_filtro || fin_f)
            lvl_f <= s2;
    end

    assign nivel = sin_filtro ? s2 : lvl_f;

    // detector de flanco
    reg prev;
    always @(posedge clk) begin
        if (rst) prev <= 1'b0;
        else     prev <= nivel;
    end

    // pulso registrado: corta el camino s2 -> contadores (fan-out ~140)
    always @(posedge clk) begin
        if (rst) pulso <= 1'b0;
        else     pulso <= (cfg_edge[0] &  nivel & ~prev) |
                          (cfg_edge[1] & ~nivel &  prev);
    end

endmodule
