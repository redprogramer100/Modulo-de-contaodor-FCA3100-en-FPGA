// ============================================================================
// medidor_frec: frecuencia reciproca de un canal (como el FCA3000).
// Dentro de cada ventana guarda la marca de tiempo del primer flanco (t0),
// cuenta N = flancos - 1 y, en cada flanco despues del primero, M = ts - t0
// (resta modulo 2^32): al final de la ventana M = ciclos entre el primer y
// el ultimo flanco. f = N*f_clk/M.
// Cierre y copia (los maneja nucleo_medicion para todos los canales a la
// vez): tras win_tick, congela = 1 deja de aceptar flancos; con desplaza = 1
// n y m toman los valores del canal siguiente (cadena de desplazamiento
// hacia el canal 0, que se escribe en la RAM); reinicia = 1 empieza la
// ventana nueva (un flanco en ese ciclo es el primero de la ventana).
// Prioridad: rst/reinicia > desplaza > flanco.
// Puertos: pulso; ts (marca global de 32 b); congela, desplaza, reinicia;
//   n_sig, m_sig (del canal siguiente); n, m, hay (>= 1 flanco),
//   dos (>= 2 flancos).
// Latencia: 1 ciclo. La ventana no debe superar 2^32 ciclos (42.9 s).
// ============================================================================
module medidor_frec #(
    parameter W = 32
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         pulso,
    input  wire [W-1:0] ts,
    input  wire         congela,
    input  wire         desplaza,
    input  wire         reinicia,
    input  wire [W-1:0] n_sig,
    input  wire [W-1:0] m_sig,
    output reg  [W-1:0] n,
    output reg  [W-1:0] m,
    output reg          hay,
    output reg          dos
);

    reg [W-1:0] t0;

    wire acepta = pulso & ~congela;

    always @(posedge clk) begin
        if (rst || reinicia) begin
            n <= {W{1'b0}};
            m <= {W{1'b0}};
        end else if (desplaza) begin
            n <= n_sig;
            m <= m_sig;
        end else if (acepta && hay) begin
            n <= n + 1'b1;
            m <= ts - t0;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            hay <= 1'b0;
            dos <= 1'b0;
        end else if (reinicia) begin
            hay <= pulso;
            dos <= 1'b0;
        end else if (acepta) begin
            hay <= 1'b1;
            dos <= hay;
        end
    end

    always @(posedge clk) begin
        if ((reinicia && pulso) || (acepta && !hay))
            t0 <= ts;
    end

endmodule
