// ============================================================================
// botones: sincronizador 2FF + antirrebote (DEB_MS) del selector y de los
// tres botones (activos en bajo), con deteccion de flancos.
// Salidas: modo_manual (nivel filtrado del selector == SEL_MANUAL_NIVEL),
//   evt_modo (pulso al cambiar el selector), p_inicio / p_final (pulso al
//   pulsar), p_reset_corto (pulso al soltar RESET si estuvo pulsado menos de
//   LARGO_MS; la pulsacion larga la atiende reset_sys).
// tick_1ms: base de 1 ms compartida (del temporizador_gate).
// Durante rst los niveles filtrados siguen a la entrada: no hay eventos
// falsos al salir del reset.
// Latencia: 2 ciclos + DEB_MS ms (+-1 ms) + 1 ciclo.
// ============================================================================
module botones #(
    parameter DEB_MS           = 20,
    parameter LARGO_MS         = 2000,
    parameter SEL_MANUAL_NIVEL = 0
) (
    input  wire clk,
    input  wire rst,
    input  wire tick_1ms,
    input  wire sw_selector_i,
    input  wire btn_inicio_n,
    input  wire btn_final_n,
    input  wire btn_reset_n,
    output wire modo_manual,
    output reg  evt_modo,
    output reg  p_inicio,
    output reg  p_final,
    output reg  p_reset_corto
);

    function integer clog2;
        input integer v;
        integer i;
        begin
            clog2 = 1;
            for (i = 2; i < v; i = i * 2)
                clog2 = clog2 + 1;
        end
    endfunction

    localparam integer DW = clog2(DEB_MS + 1);
    localparam integer LW = clog2(LARGO_MS + 1);

    wire tick = tick_1ms;

    // 0 selector, 1 inicio, 2 final, 3 reset
    wire [3:0] crudo = {btn_reset_n, btn_final_n, btn_inicio_n, sw_selector_i};

    reg [3:0] s1 /* synthesis preserve */;
    reg [3:0] s2 /* synthesis preserve */;
    always @(posedge clk) begin
        s1 <= crudo;
        s2 <= s1;
    end

    wire [3:0] db;     // niveles filtrados
    reg [3:0] db_ant;  // nivel filtrado del ciclo anterior

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_deb
            reg [DW-1:0] c;
            reg          d;
            always @(posedge clk) begin
                if (rst) begin
                    c <= {DW{1'b0}};
                    d <= s2[g];
                end else if (s2[g] == d) begin
                    c <= {DW{1'b0}};
                end else if (tick) begin
                    if (c >= DEB_MS - 1) begin
                        c <= {DW{1'b0}};
                        d <= s2[g];
                    end else begin
                        c <= c + 1'b1;
                    end
                end
            end
            assign db[g] = d;
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) db_ant <= s2;
        else     db_ant <= db;
    end

    assign modo_manual = (db[0] == SEL_MANUAL_NIVEL[0]);

    // duracion de la pulsacion de RESET
    reg [LW-1:0] dur;
    always @(posedge clk) begin
        if (rst || db[3])
            dur <= {LW{1'b0}};
        else if (tick && dur != LARGO_MS)
            dur <= dur + 1'b1;
    end

    always @(posedge clk) begin
        if (rst) begin
            evt_modo      <= 1'b0;
            p_inicio      <= 1'b0;
            p_final       <= 1'b0;
            p_reset_corto <= 1'b0;
        end else begin
            evt_modo      <= db[0] ^ db_ant[0];
            p_inicio      <= ~db[1] &  db_ant[1];
            p_final       <= ~db[2] &  db_ant[2];
            p_reset_corto <=  db[3] & ~db_ant[3] & (dur != LARGO_MS);
        end
    end

endmodule
