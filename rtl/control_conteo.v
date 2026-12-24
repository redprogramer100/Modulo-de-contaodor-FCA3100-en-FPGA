// ============================================================================
// control_conteo: maquina de estados IDLE/ARM/CONT/FIN.
// Ordenes: cmd_* (UART, ignoradas en modo manual) y pulsos de botones
// (INICIO/FINAL solo en modo manual; RESET corto = CLR en ambos modos).
// Prioridad en un mismo ciclo: CLR > STOP > START/GATE > fin de retardo o de
// compuerta.
// ocupado: el nucleo esta copiando los contadores a la RAM de valores
//   finales (NUM_CH+1 ciclos tras cerrar o borrar). Un START/GATE/INICIO que
//   llega entonces queda pendiente y se ejecuta al terminar la copia
//   (retraso maximo NUM_CH+2 ciclos), para no borrar los contadores a medio
//   copiar.
// Salidas (pulsos de 1 ciclo): armar (GATE con retardo) y abrir (abre la
//   compuerta; borra contadores) registradas, 1 ciclo despues de aceptar la
//   orden (estado ya cambio); temporizado (registrada, acompana a abrir)
//   indica el tipo de compuerta. clr_all (registrada: borra contadores,
//   tiempo y valores finales) sale 1 ciclo despues de aceptar CLR; el estado
//   pasa a IDLE en el ciclo de la orden. cerrar es combinacional.
//   gate_en sube en el flanco que sigue a abrir.
// Salidas registradas: estado, mask_activa, gate_en, fin_p (= cerrar
//   retrasado 1 ciclo: arranca la copia de valores finales con la compuerta
//   ya cerrada).
// Latencia: orden en el ciclo k -> estado/gate_en cambian tras el flanco k.
// ============================================================================
module control_conteo (
    input  wire        clk,
    input  wire        rst,
    input  wire        cmd_start,
    input  wire        cmd_gate,
    input  wire        cmd_stop,
    input  wire        cmd_clr,
    input  wire [7:0]  cmd_mask,
    input  wire [31:0] gate_dly_ms,
    input  wire [31:0] man_gate_ms,
    input  wire        modo_manual,
    input  wire        b_inicio,
    input  wire        b_final,
    input  wire        b_reset_corto,
    input  wire        dly_listo,
    input  wire        gate_listo,
    input  wire        ocupado,
    output reg  [1:0]  estado,
    output reg  [7:0]  mask_activa,
    output reg         gate_en,
    output reg         armar,
    output reg         abrir,
    output wire        cerrar,
    output reg         clr_all,
    output reg         temporizado,
    output reg         abrir_libre,   // abrir de un conteo libre (registrada)
    output reg         fin_p
);

    localparam [1:0] IDLE = 2'd0, ARM = 2'd1, CONT = 2'd2, FIN = 2'd3;

    wire est_libre  = (estado == IDLE) | (estado == FIN);
    wire est_activo = (estado == ARM)  | (estado == CONT);

    // pedidos de inicio pendientes mientras el nucleo esta ocupado
    reg  p_start, p_gate, p_ini;
    wire r_start = cmd_start | p_start;
    wire r_gate  = cmd_gate  | p_gate;
    wire r_ini   = b_inicio  | p_ini;

    wire start_req = modo_manual ? r_ini : (r_start | r_gate);
    wire stop_req  = modo_manual ? b_final : cmd_stop;
    // comparaciones de configuracion registradas (camino critico): la
    // configuracion se escribe al menos un ciclo antes de la orden
    reg dly_nz, man_nz;
    always @(posedge clk) begin
        dly_nz <= (gate_dly_ms != 32'd0);
        man_nz <= (man_gate_ms != 32'd0);
    end

    wire con_ret   = ~modo_manual & r_gate & dly_nz;

    wire temp_c = modo_manual ? man_nz : r_gate;
    wire clr_c = (~modo_manual & cmd_clr) | b_reset_corto;

    wire go = ~clr_c & ~ocupado & est_libre & start_req;

    wire armar_c = go & con_ret;
    wire abrir_c = (go & ~con_ret) |
                    (~clr_c & ~stop_req & (estado == ARM) & dly_listo);
    assign cerrar = ~clr_c & est_activo &
                    (stop_req | ((estado == CONT) & gate_listo));

    // ordenes registradas hacia el temporizador y los contadores (cortan el
    // camino critico orden -> carga de 32/48 bits). La compuerta se abre un
    // ciclo despues de aceptar la orden; la duracion no cambia.
    always @(posedge clk) begin
        if (rst) begin
            armar       <= 1'b0;
            abrir       <= 1'b0;
            temporizado <= 1'b0;
            abrir_libre <= 1'b0;
            clr_all     <= 1'b0;
        end else begin
            clr_all     <= clr_c;
            armar       <= armar_c & ~cerrar;
            abrir       <= abrir_c & ~cerrar;
            temporizado <= temp_c;
            abrir_libre <= go & ~con_ret & ~temp_c & ~cerrar;
        end
    end

    always @(posedge clk) begin
        if (rst || clr_c || !ocupado) begin
            p_start <= 1'b0;
            p_gate  <= 1'b0;
            p_ini   <= 1'b0;
        end else begin
            p_start <= r_start;
            p_gate  <= r_gate;
            p_ini   <= r_ini;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            estado      <= IDLE;
            mask_activa <= 8'd0;
            gate_en     <= 1'b0;
            fin_p       <= 1'b0;
        end else begin
            fin_p <= cerrar;
            if (clr_c) begin
                estado  <= IDLE;
                gate_en <= 1'b0;
            end else if (cerrar) begin
                estado  <= FIN;
                gate_en <= 1'b0;
            end else begin
                if (abrir)          // abrir ya registrado
                    gate_en <= 1'b1;
                if (armar_c) begin
                    estado      <= ARM;
                    mask_activa <= cmd_mask;
                end else if (abrir_c) begin
                    estado <= CONT;
                    if (go)
                        mask_activa <= cmd_mask;
                end
            end
        end
    end

endmodule
