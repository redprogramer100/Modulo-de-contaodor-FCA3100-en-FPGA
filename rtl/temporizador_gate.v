// ============================================================================
// temporizador_gate: retardo, compuerta por tiempo exacta, aviso y tiempo
// transcurrido.
// - Preescalador de 1 ms (CLK_HZ/1000 ciclos) que se pone en cero en el ciclo
//   de armar y en el de abrir: la compuerta dura exactamente
//   duracion * CLK_HZ/1000 ciclos. Su tick (tick_1ms) se comparte con los
//   botones y la ventana de frecuencia (alli un salto de < 1 ms no importa).
// - Un solo contador descendente rest (ms) sirve para el retardo (fase RET)
//   y para la compuerta temporizada (fase TMP). No hay comparaciones anchas
//   salvo rest <= warn_ms (aviso) y rest == 1 (fin).
// - t: ciclos con gate_en = 1 (48 b). Se copia a t_snap con snap y a t_fin
//   con fin.
// Puertos: armar/abrir/cerrar/clr_all: pulsos de control_conteo.
//   temporizado: en el ciclo de abrir (desde IDLE/FIN), 1 = por tiempo,
//   0 = libre. Duracion al abrir: gate_ms si se viene de ARM o en modo
//   automatico; man_gate_ms en modo manual. dly_ms se lee al armar.
//   dly_listo / gate_listo: pulsos combinacionales en el ultimo ciclo del
//   retardo o de la compuerta. evt_warn: pulso registrado, una vez por
//   medicion, el primer ciclo con rest <= warn_ms (warn_ms = 0: nunca; si
//   warn_ms >= duracion sale al abrir). rest_ms_snap: ms que faltan para que
//   termine la fase en curso (en ARM, el retardo; 0 si es libre o inactivo).
// Requiere CLK_HZ >= 2000 (P >= 2).
// Latencia: abrir en el ciclo k -> gate_en=1 desde k+1; gate_listo en el
//   ciclo k + dur*P (ultimo ciclo con gate_en=1).
// ============================================================================
module temporizador_gate #(
    parameter CLK_HZ = 100_000_000,
    parameter T_W    = 48
) (
    input  wire           clk,
    input  wire           rst,
    input  wire           armar,
    input  wire           abrir,
    input  wire           cerrar,
    input  wire           clr_all,
    input  wire           temporizado,
    input  wire           abrir_libre,
    input  wire           modo_manual,
    input  wire           gate_en,
    input  wire [31:0]    dly_ms,
    input  wire [31:0]    gate_ms,
    input  wire [31:0]    man_gate_ms,
    input  wire [31:0]    warn_ms,
    input  wire           snap,
    input  wire           fin,
    output wire           tick_1ms,
    output wire           dly_listo,
    output wire           gate_listo,
    output reg            evt_warn,
    output reg  [T_W-1:0] t_snap,
    output reg  [T_W-1:0] t_fin,
    output reg  [31:0]    rest_ms_snap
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

    localparam integer P  = (CLK_HZ / 1000 < 1) ? 1 : CLK_HZ / 1000;
    localparam integer PW = clog2(P);

    // preescalador de 1 ms con puesta a cero sincronica. tick es un registro
    // (vale 1 en el ciclo en que presc == P-1) para cortar el camino critico.
    reg  [PW-1:0] presc;
    reg           tick;
    assign tick_1ms = tick;
    always @(posedge clk) begin
        if (rst || armar || abrir || tick) begin
            presc <= {PW{1'b0}};
            tick  <= (P == 1);
        end else begin
            presc <= presc + 1'b1;
            tick  <= (presc == P - 2);
        end
    end

    // fase: ret = retardo, tmp = compuerta por tiempo (libre: ninguna)
    reg ret, tmp;
    wire cuenta = ret | tmp;

    reg [31:0] rest;
    // rest == 1 registrado: rest cambia solo en tick o al cargar, y el
    // siguiente tick llega P >= 2 ciclos despues
    // rest - 1 tambien registrado (saca la cadena de acarreo del camino de
    // carga de rest)
    reg rest_uno;
    reg [31:0] rest_m1;
    always @(posedge clk) begin
        rest_uno <= (rest == 32'd1);
        rest_m1  <= rest - 32'd1;
    end

    assign dly_listo  = ret & tick & rest_uno;
    assign gate_listo = tmp & tick & rest_uno;

    wire de_arm = ret;   // abrir desde ARM
    wire [31:0] dur_abrir = (de_arm | ~modo_manual) ? gate_ms : man_gate_ms;

    always @(posedge clk) begin
        if (rst || clr_all || cerrar) begin
            ret <= 1'b0;
            tmp <= 1'b0;
        end else if (armar) begin
            ret <= 1'b1;
            tmp <= 1'b0;
        end else if (abrir) begin
            ret <= 1'b0;
            tmp <= de_arm | temporizado;
        end
    end

    // rest vale 0 fuera de RET/TMP (asi rest_ms_snap no necesita mux). Tras
    // cerrar se borra un ciclo despues (con fin) para sacar cerrar del camino
    // critico; al cerrar por tiempo ya vale 0.
    always @(posedge clk) begin
        if (rst || clr_all || fin || abrir_libre)
            rest <= 32'd0;
        else if (armar)
            rest <= dly_ms;
        else if (abrir)
            rest <= dur_abrir;
        else if (tick && cuenta)
            rest <= rest_m1;
    end

    // aviso: una vez por compuerta
    // la comparacion se registra (camino critico); tmp_d evita usar el
    // resultado viejo en el primer ciclo tras cargar rest
    reg warn_hecho, warn_le, tmp_d;
    always @(posedge clk) begin
        warn_le <= (rest <= warn_ms);
        tmp_d   <= tmp;
    end
    wire warn_cond = tmp & tmp_d & ~warn_hecho & warn_le & ~cerrar & ~clr_all;
    always @(posedge clk) begin
        if (rst || abrir) begin
            warn_hecho <= 1'b0;
            evt_warn   <= 1'b0;
        end else begin
            evt_warn <= warn_cond;
            if (warn_cond) warn_hecho <= 1'b1;
        end
    end

    // tiempo transcurrido
    reg [T_W-1:0] t;
    always @(posedge clk) begin
        if (rst || clr_all || armar || abrir)
            t <= {T_W{1'b0}};
        else if (gate_en)
            t <= t + 1'b1;
    end

    always @(posedge clk) begin
        if (snap)
            t_snap <= t;
    end

    always @(posedge clk) begin
        if (snap)
            rest_ms_snap <= rest;
    end

    always @(posedge clk) begin
        if (rst || clr_all)
            t_fin <= {T_W{1'b0}};
        else if (fin)
            t_fin <= t;
    end

endmodule
