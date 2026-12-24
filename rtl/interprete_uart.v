// interprete_uart: protocolo de comandos ASCII del contador IBMETRO (especificacion 1.1,
// sec. 7, 8 y 11).
//
// Estructura:
//   uart_rx -> fifo RX (512 B, M4K) -> analizador en flujo -> ejecutor/impresor -> fifo TX (512 B, M4K) -> uart_tx
//
// Analizador: procesa la linea caracter por caracter (no la guarda). La palabra clave se
// reconoce por (longitud, hash de 24 bits) con una tabla en M4K (rtl/gen/comandos.hex,
// indexada por f_cmd_indice(hash); se comparan la longitud y el hash completos). Los
// argumentos se acumulan al vuelo: arg 1 = numero de 32 bits o lista de canales; arg 2 =
// numero 0..255, lista o un caracter (R/F/B/O).
//
// snap: pulso de 1 ciclo al procesar el fin de linea de una linea no vacia, antes de
// ejecutar el comando. Con la FIFO RX vacia la latencia es fija: 5 ciclos despues de que
// uart_rx decide el bit de parada del CR/LF. El analizador queda detenido hasta que termina
// la respuesta, asi los registros sombra del nucleo no cambian mientras se imprimen.
//
// Lectura del nucleo (sec. 11.2): rd_canal = canal en curso, rd_campo = 0 snap, 1 fin, 2 N,
// 3 M. rd_dato llega RD_LAT ciclos despues de la direccion (parametro, igual al del nucleo);
// el interprete lo registra a la entrada (rd_q, sin logica delante) y compara en un registro
// mas, asi lee en E_LD RD_LAT + 2 ciclos despues de poner la direccion en E_SEQ. N y M de un canal se leen M, N, M: si la segunda M no coincide (se cerro una
// ventana en medio) se vuelve a leer, asi N y M son siempre de la misma ventana.
//
// Ejecutor: valida (ERR 5, 1, 2, 3, 4 en ese orden), aplica la orden y recorre el
// microprograma de la respuesta (rtl/gen/micro.hex, generado por generar_tablas.py):
// pasos de texto de la ROM, caracter, numero y lectura del nucleo. Un numero se carga
// en mul_div_seq (X), se escala por 10^n y se divide si hace falta, y pasa en serie a
// bin2bcd_seq; los digitos salen por indice. T en ns = t*10^T_MUL10/T_DIV; frecuencia en
// mHz = N*10^F_MUL10/M.
// ocupado: 1 desde el snap de un comando hasta el fin de su respuesta y mientras sale un
// mensaje espontaneo. Lo usa lcd_estado para no pedir snap ni leer el nucleo (sec. 11.9).
// Los mensajes espontaneos (!WARN, !FIN, !ALM, !MODO) quedan pendientes en una bandera
// cada uno y salen solo cuando el ejecutor esta libre: nunca cortan una respuesta.
//
// ROM de textos y tabla de comandos: $readmemh(ROM_ARCHIVO) y $readmemh(CMD_ARCHIVO). Los
// valores por defecto "../rtl/gen/..." valen tanto desde quartus/ (donde corre Quartus)
// como desde sim/ (donde corre ModelSim).
// Los include "comandos.vh" y "textos.vh" estan en rtl/gen: vlog con +incdir+../rtl/gen y
// en el .qsf SEARCH_PATH ../rtl/gen.
module interprete_uart #(
    parameter CLK_HZ      = 100_000_000,
    parameter BAUD        = 115200,
    parameter NUM_CH      = 4,                 // 1..8
    parameter RD_LAT      = 2,                 // latencia de rd_dato del nucleo (1 o 2)
    // T[ns] = t[ciclos] * 10^T_MUL10 / T_DIV  (100 MHz: 10^1 / 1; 50 MHz: 10^2 / 5)
    parameter T_MUL10     = 1,
    parameter T_DIV       = 1,
    // f[mHz] = N * 10^F_MUL10 / M, con 10^F_MUL10 = CLK_HZ*1000 (100 MHz: 11)
    parameter F_MUL10     = 11,
    parameter ROM_ARCHIVO = "../rtl/gen/textos.hex",
    parameter CMD_ARCHIVO = "../rtl/gen/comandos.hex",
    parameter MICRO_ARCHIVO = "../rtl/gen/micro.hex"
) (
    input              clk,
    input              rst,
    input              rx_i,
    output             tx_o,
    output reg         cmd_start,
    output reg         cmd_gate,
    output reg         cmd_stop,
    output reg         cmd_clr,
    output     [7:0]   cmd_mask,
    output reg [31:0]  gate_ms,
    output reg [31:0]  gate_dly_ms,
    output reg [31:0]  warn_ms,
    output     [31:0]  freq_gate_ms,
    output reg [31:0]  man_gate_ms,
    output     [31:0]  cfg_src,
    output     [15:0]  cfg_edge,
    output     [63:0]  cfg_filt,
    output reg         snap,
    output reg         alm_clr,
    input      [1:0]   estado,
    input              modo_manual,
    input      [7:0]   mask_activa,
    output     [2:0]   rd_canal,
    output reg [1:0]   rd_campo,
    input      [39:0]  rd_dato,
    input      [47:0]  t_snap,
    input      [47:0]  t_fin,
    input      [31:0]  rest_ms_snap,
    input      [7:0]   frq_ok,
    input              evt_fin,
    input              evt_warn,
    input              evt_modo,
    input      [7:0]   alm_in,
    output reg [7:0]   alm_uart,
    output reg         actividad,
    output reg         err_cmd,
    // 1 desde el ciclo del snap de un comando (fin de linea) hasta que el ejecutor
    // vuelve a E_IDLE, y mientras imprime un mensaje espontaneo (sec. 11.9)
    output             ocupado
);

`include "comandos.vh"
`include "textos.vh"
`include "micro.vh"

    // ---------------------------------------------------------------- constantes
    localparam [31:0] SRC_DEF  = 32'hB731A631;   // CH8..CH1 = 11,7,3,1,10,6,3,1 (CH1=BNC1 5V, CH2=BNC2 5V, sec. 11.10)
    localparam [8:0]  M_CH9    = (9'd1 << NUM_CH) - 9'd1;
    localparam [7:0]  M_CH     = M_CH9[7:0];              // canales existentes
    localparam [31:0] CH_MAX32 = NUM_CH - 1;
    localparam [2:0]  CH_MAX   = CH_MAX32[2:0];
    localparam [31:0] MAX_GATE = 32'd2_592_000_000;         // 30 dias en ms
    // FREQ:GATE: M es de 32 bits; 2^32 ciclos a 100 MHz = 42,9 s (sec. 11.3)
    localparam [31:0] MAX_FGATE = 32'd40_000;
    localparam [31:0] K_SRC    = {{4{M_CH[7]}}, {4{M_CH[6]}}, {4{M_CH[5]}}, {4{M_CH[4]}},
                                  {4{M_CH[3]}}, {4{M_CH[2]}}, {4{M_CH[1]}}, {4{M_CH[0]}}};
    localparam [15:0] K_EDGE   = {{2{M_CH[7]}}, {2{M_CH[6]}}, {2{M_CH[5]}}, {2{M_CH[4]}},
                                  {2{M_CH[3]}}, {2{M_CH[2]}}, {2{M_CH[1]}}, {2{M_CH[0]}}};
    localparam [63:0] K_FILT   = {{8{M_CH[7]}}, {8{M_CH[6]}}, {8{M_CH[5]}}, {8{M_CH[4]}},
                                  {8{M_CH[3]}}, {8{M_CH[2]}}, {8{M_CH[1]}}, {8{M_CH[0]}}};
    localparam [31:0] T_DIV_C  = T_DIV;
    localparam [4:0]  BCD_ND   = 16;                      // digitos del conversor
    localparam        T_DIVIDE = (T_DIV != 1);

    // ---------------------------------------------------------------- UART y FIFOs
    wire [7:0] rx_dato;
    wire       rx_val, rx_ferr;
    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst(rst), .rx_i(rx_i),
        .dato(rx_dato), .valido(rx_val), .err_trama(rx_ferr));

    wire       rxf_rd;
    wire [7:0] rxf_q;
    wire       rxf_vacia, rxf_llena;
    fifo_tx #(.AW(9)) u_frx (
        .clk(clk), .rst(rst), .wr(rx_val), .din(rx_dato), .rd(rxf_rd),
        .dout(rxf_q), .vacia(rxf_vacia), .llena(rxf_llena), .cuenta());

    reg        tx_wr;            // combinacional (ejecutor)
    reg  [7:0] tx_d;
    wire       txf_rd;
    wire [7:0] txf_q;
    wire       txf_vacia, txf_llena;
    fifo_tx #(.AW(9)) u_ftx (
        .clk(clk), .rst(rst), .wr(tx_wr), .din(tx_d), .rd(txf_rd),
        .dout(txf_q), .vacia(txf_vacia), .llena(txf_llena), .cuenta());

    wire tx_listo;
    reg  tx_lee;                 // 1 = se leyo la FIFO: txf_q es valido y uart_tx lo carga
    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (
        .clk(clk), .rst(rst), .dato(txf_q), .cargar(tx_lee),
        .tx_o(tx_o), .listo(tx_listo));

    // rd en el ciclo k -> txf_q valido en k+1 (tx_lee) -> uart_tx ocupado desde k+2
    assign txf_rd = ~txf_vacia & tx_listo & ~tx_lee;
    always @(posedge clk) begin
        if (rst) tx_lee <= 1'b0;
        else     tx_lee <= txf_rd;
    end

    // ---------------------------------------------------------------- analizador
    reg        cmd_pend;         // hay una linea completa esperando o en ejecucion
    wire       fin_cmd;          // el ejecutor termino la respuesta del comando
    reg        p_lee;            // rxf_q es valido este ciclo
    reg        p_dato;           // rxb (byte registrado) es valido este ciclo
    reg  [7:0] rxb;              // registro a la salida de la FIFO (la M4K no va a la logica)
    assign rxf_rd = ~rxf_vacia & ~cmd_pend & ~p_lee & ~p_dato;
    always @(posedge clk) begin
        rxb   <= rxf_q;
        p_lee <= ~rst & rxf_rd;
    end

    wire [7:0] c_up   = (rxb >= 8'h61 && rxb <= 8'h7A) ? (rxb - 8'd32) : rxb;
    wire       es_eol = (rxb == 8'h0D) || (rxb == 8'h0A);
    wire       es_esp = (rxb == 8'h20) || (rxb == 8'h09);
    wire       es_dig = (c_up[7:4] == 4'h3) && (c_up[3:0] <= 4'd9);
    wire       es_lst = (c_up[7:4] == 4'h3) && (c_up[3:0] >= 4'd1) && (c_up[3:0] <= NUM_CH);
    wire       es_com = (c_up == 8'h2C);
    wire [3:0] dig    = c_up[3:0];
    wire [2:0] lst_i  = c_up[2:0] - 3'd1;

    reg        has_kw, muy_largo, en_tok, extra;
    reg [6:0]  largo;
    reg [1:0]  campo;
    reg [23:0] kh;
    reg [5:0]  kl;
    reg  [4:0] cmd_cod;          // registrado (tabla M4K -> comparacion -> registro)
    // argumento 1: numero de 32 bits o lista
    reg        a1_p, a1_nbad, a1_lbad, a1_pd;
    reg [31:0] a1_num;
    reg [7:0]  a1_mask;
    // argumento 2: numero 0..255, lista o caracter
    reg        a2_p, a2_nbad, a2_lbad, a2_pd;
    reg [7:0]  a2_num;
    reg [7:0]  a2_mask, a2_c;
    reg        a2_uno;           // el argumento tiene un solo caracter

    // a1: si ya vale mas de 259200000 el resultado pasa de MAX_GATE: se marca invalido
    // y asi el producto de 32 bits nunca desborda.
    // a1*10 + dig con un solo sumador: 2*(a1 + 4*a1 + dig/2) + dig[0]; dig/2 (0..4) entra en
    // los 2 bits bajos de 4*a1 (que valen 0) y, si vale 4, como 3 + acarreo de entrada.
    wire [2:0]  dig_m  = dig[3:1];
    wire [1:0]  dig_lo = dig_m[2] ? 2'b11 : dig_m[1:0];
    wire [31:0] a1_x5  = a1_num + {a1_num[29:0], dig_lo} + {31'd0, dig_m[2]};
    wire [31:0] a1_n10 = {a1_x5[30:0], dig[0]};
    wire        a1_gde = (a1_num > 32'd259_200_000);
    wire [11:0] a2_n10 = ({4'd0, a2_num} << 3) + ({4'd0, a2_num} << 1) + {8'd0, dig};
    wire [23:0] kh_sig = {kh[18:0], kh[23:19]} ^ {16'd0, c_up};

    always @(posedge clk) begin
        snap      <= 1'b0;
        actividad <= 1'b0;
        if (rst) p_dato <= 1'b0;
        else     p_dato <= p_lee;

        if (rst || fin_cmd || (p_dato && es_eol && !has_kw)) begin
            // linea nueva (o linea vacia / solo espacios: se ignora)
            if (rst || fin_cmd) cmd_pend <= 1'b0;
            has_kw <= 1'b0; muy_largo <= 1'b0; en_tok <= 1'b0; extra <= 1'b0;
            largo <= 7'd0; campo <= 2'd0; kh <= 24'd0; kl <= 6'd0;
            a1_p <= 1'b0; a1_nbad <= 1'b0; a1_lbad <= 1'b0; a1_pd <= 1'b0;
            a1_num <= 32'd0; a1_mask <= 8'd0;
            a2_p <= 1'b0; a2_nbad <= 1'b0; a2_lbad <= 1'b0; a2_pd <= 1'b0;
            a2_num <= 8'd0; a2_mask <= 8'd0; a2_c <= 8'd0; a2_uno <= 1'b0;
        end else if (p_dato) begin
            if (es_eol) begin
                snap      <= 1'b1;
                actividad <= 1'b1;
                cmd_pend  <= 1'b1;
            end else begin
                if (largo != 7'd64) largo <= largo + 7'd1;
                if (largo >= 7'd63) muy_largo <= 1'b1;     // este es el caracter 64
                if (es_esp) begin
                    if (en_tok) begin
                        en_tok <= 1'b0;
                        if (campo != 2'd3) campo <= campo + 2'd1;
                    end
                end else begin
                    en_tok <= 1'b1;
                    case (campo)
                        2'd0: begin
                            has_kw <= 1'b1;
                            kh     <= kh_sig;
                            if (kl != 6'd63) kl <= kl + 6'd1;
                        end
                        2'd1: begin
                            a1_p <= 1'b1;
                            if (es_dig && !a1_gde) a1_num <= a1_n10;
                            else a1_nbad <= 1'b1;
                            if (es_lst) begin
                                if (a1_pd) a1_lbad <= 1'b1;
                                a1_mask <= a1_mask | (8'd1 << lst_i);
                                a1_pd   <= 1'b1;
                            end else begin
                                if (!es_com || !a1_pd) a1_lbad <= 1'b1;
                                a1_pd <= 1'b0;
                            end
                        end
                        2'd2: begin
                            a2_p   <= 1'b1;
                            a2_uno <= !a2_p;
                            if (!a2_p) a2_c <= c_up;
                            if (es_dig && a2_n10[11:8] == 4'd0) a2_num <= a2_n10[7:0];
                            else a2_nbad <= 1'b1;
                            if (es_lst) begin
                                if (a2_pd) a2_lbad <= 1'b1;
                                a2_mask <= a2_mask | (8'd1 << lst_i);
                                a2_pd   <= 1'b1;
                            end else begin
                                if (!es_com || !a2_pd) a2_lbad <= 1'b1;
                                a2_pd <= 1'b0;
                            end
                        end
                        default: extra <= 1'b1;
                    endcase
                end
            end
        end
    end

    // tabla de comandos (M4K): kh no cambia desde el fin de linea hasta fin_cmd. Del ultimo
    // caracter de la palabra clave a ex_err hay 5 registros; el ejecutor espera en E_VAL.
    (* ramstyle = "M4K" *) reg [35:0] tabla_cmd [0:255];   // bit 35 sin uso
    initial $readmemh(CMD_ARCHIVO, tabla_cmd);
    reg [35:0] tc_q1, tc_q;      // tc_q es el registro de salida de la M4K
    always @(posedge clk) begin
        tc_q1   <= tabla_cmd[f_cmd_indice(kh)];
        tc_q    <= tc_q1;
        cmd_cod <= (tc_q[29:0] == {kl, kh}) ? tc_q[34:30] : CMD_NINGUNO;
    end

    // ---------------------------------------------------------------- validacion (comb.)
    wire       args0  = !a1_p && !extra;
    wire       args1  = a1_p && !a2_p && !extra;
    wire       args2  = a2_p && !extra;
    wire       n1_ok  = a1_p & ~a1_nbad;
    wire       n2_ok  = a2_p & ~a2_nbad;
    wire       n1_nz  = (a1_num != 32'd0);
    wire       ch_ok  = n1_ok && n1_nz && (a1_num[31:4] == 28'd0) && (a1_num[3:0] <= NUM_CH);
    wire       l1_ok  = a1_p & ~a1_lbad & a1_pd;
    wire       l2_ok  = a2_p & ~a2_lbad & a2_pd;
    wire       ocup   = (estado == 2'd1) || (estado == 2'd2);
    wire       g_ok   = n1_ok && (a1_num <= MAX_GATE);
    wire       e2_ok  = a2_uno &&
                        (a2_c == 8'h52 || a2_c == 8'h46 || a2_c == 8'h42 || a2_c == 8'h4F);  // R F B O
    wire [1:0] e2_cod = (a2_c == 8'h52) ? 2'b01 :
                        (a2_c == 8'h46) ? 2'b10 :
                        (a2_c == 8'h42) ? 2'b11 : 2'b00;
    wire [2:0] ch_arg = a1_num[2:0] - 3'd1;

    reg       arg_ok, chk_man, chk_ocu;
    reg [2:0] ex_err_c, ex_err;  // ex_err registrado
    always @(posedge clk) ex_err <= ex_err_c;
    always @* begin
        arg_ok  = 1'b0;
        chk_man = 1'b0;
        chk_ocu = 1'b0;
        case (cmd_cod)
            CMD_IDN, CMD_RST, CMD_HELP, CMD_STAT, CMD_ALM, CMD_ALM_CLR:
                arg_ok = args0;
            CMD_STOP, CMD_CLR: begin
                arg_ok  = args0;
                chk_man = 1'b1;
            end
            CMD_START: begin
                arg_ok  = args0 || (args1 && l1_ok);
                chk_man = 1'b1;
                chk_ocu = 1'b1;
            end
            CMD_GATE: begin
                arg_ok  = g_ok && n1_nz && (args1 || (args2 && l2_ok));
                chk_man = 1'b1;
                chk_ocu = 1'b1;
            end
            CMD_GATE_DEL:              arg_ok = args1 && g_ok;
            CMD_GATE_WARN, CMD_GATE_MAN: arg_ok = args1 && n1_ok;
            CMD_COUNT, CMD_FINAL, CMD_FREQ:
                arg_ok = args0 || (args1 && ch_ok);
            CMD_FREQ_GATE:
                arg_ok = args1 && n1_ok && n1_nz && (a1_num <= MAX_FGATE);
            CMD_CH_EDGE: arg_ok = args2 && ch_ok && e2_ok;
            CMD_CH_SRC:  arg_ok = args2 && ch_ok && n2_ok && (a2_num <= 8'd11);
            CMD_CH_FILT: arg_ok = args2 && ch_ok && n2_ok;
            CMD_CH_Q:    arg_ok = args1 && ch_ok;
            default:     arg_ok = 1'b0;
        endcase
        if (muy_largo)                    ex_err_c = 3'd5;
        else if (cmd_cod == CMD_NINGUNO)  ex_err_c = 3'd1;
        else if (!arg_ok)                 ex_err_c = 3'd2;
        else if (chk_man && modo_manual)  ex_err_c = 3'd3;
        else if (chk_ocu && ocup)         ex_err_c = 3'd4;
        else                              ex_err_c = 3'd0;
    end

    // ---------------------------------------------------------------- configuracion
    // Registros solo para NUM_CH canales: los demas bits salen constantes (src por defecto,
    // flanco apagado, filtro 0) y el sintetizador quita sus flip-flops.
    reg [7:0]  mask_r;
    reg [31:0] src_r;
    reg [15:0] edge_r;
    reg [63:0] filt_r;
    reg [15:0] fgate_r;
    assign cmd_mask     = mask_r & M_CH;
    assign cfg_src      = (src_r & K_SRC) | (SRC_DEF & ~K_SRC);
    assign cfg_edge     = edge_r & K_EDGE;
    assign cfg_filt     = filt_r & K_FILT;
    assign freq_gate_ms = {16'd0, fgate_r};

    // ---------------------------------------------------------------- ROM de textos
    (* ramstyle = "M4K" *) reg [7:0] rom [0:TXT_TAM-1];
    initial $readmemh(ROM_ARCHIVO, rom);
    reg [8:0] txt_a;
    reg [7:0] txt_n;
    reg [7:0] rom_q1, rom_q;     // rom_q: registro de salida de la M4K
    always @(posedge clk) begin
        rom_q1 <= rom[txt_a];
        rom_q  <= rom_q1;
    end

    // ---------------------------------------------------------------- ejecutor
    // Microprograma de respuestas (rtl/gen/micro.hex, 128 x 36 bits en una M4K): cada
    // respuesta es una secuencia de pasos que empieza en UP_<NOMBRE> (rtl/gen/micro.vh).
    localparam [4:0] E_IDLE = 5'd0,  E_EXEC = 5'd1,  E_PUL1 = 5'd2,  E_PUL2 = 5'd3,
                     E_BANG = 5'd4,  E_SEQ  = 5'd5,  E_TXR  = 5'd6,  E_TXW  = 5'd7,
                     E_LD   = 5'd8,  E_INI  = 5'd9,  E_MD   = 5'd10, E_NUM  = 5'd11,
                     E_DIG  = 5'd12, E_FIN  = 5'd13, E_FET  = 5'd14, E_ESP  = 5'd15,
                     E_VAL  = 5'd16, E_FET2 = 5'd17, E_TXR2 = 5'd18, E_DIG0 = 5'd19;

    (* ramstyle = "M4K" *) reg [35:0] micro [0:MICRO_N-1];
    initial $readmemh(MICRO_ARCHIVO, micro);
    reg  [6:0]  pc;
    reg  [35:0] uq1, uq;         // uq: registro de salida de la M4K (2 ciclos desde pc)
    always @(posedge clk) begin
        uq1 <= micro[pc];
        uq  <= uq1;
    end

    wire [2:0]  uk     = uq[2:0];      // tipo
    wire [2:0]  uf     = uq[5:3];      // flujo
    wire        uclr   = uq[6];
    wire [1:0]  ucampo = uq[8:7];
    wire [6:0]  utgt   = uq[15:9];
    wire [16:0] uarg   = uq[32:16];
    wire [2:0]  usel   = uq[35:33];
    wire [2:0]  usrc   = uarg[11:9];   // fuente del numero
    wire        udiv   = uarg[4];
    wire [3:0]  num_dec = uarg[3:0];

    reg [4:0]  e_st;
    reg        val_n;
    reg [2:0]  ch, ch_ult;
    reg        es_cmd, lst_pri;
    reg [2:0]  err_n;
    reg [31:0] fr_n;
    reg [39:0] rd_q;
    reg        m_dist, m_cero;     // M leida != D; D = 0
    reg [2:0]  esp_n;              // ciclos de espera de la lectura
    reg [4:0]  d_idx;
    reg        d_ini, d_pto;
    // ordenes pendientes de pulso
    reg        pp_start, pp_gate, pp_stop, pp_clr, pp_aclr;
    // mensajes espontaneos pendientes
    reg        p_warn, p_fin, p_alm, p_modo;
    reg [7:0]  alm_ant;

    assign fin_cmd  = (e_st == E_FIN) && es_cmd;
    // ocupado (sec. 11.9): cmd_pend sube en el mismo flanco que snap y baja con fin_cmd
    // (E_FIN -> E_IDLE); e_st != E_IDLE cubre ademas los mensajes espontaneos, que
    // leen el puerto de lectura (!FIN) aunque no haya comando. Toda lectura de
    // rd_dato, t_snap, t_fin y rest_ms_snap ocurre con e_st != E_IDLE.
    assign ocupado  = cmd_pend | (e_st != E_IDLE);
    assign rd_canal = ch;
    always @* rd_campo = ucampo;

    // selecciones por canal (configuracion, pequenas)
    reg  [3:0]  src_ch;
    reg  [1:0]  edg_ch;
    reg  [7:0]  fil_ch;
    always @* begin
        case (ch)
            3'd0: begin src_ch = cfg_src[3:0];   edg_ch = cfg_edge[1:0];   fil_ch = cfg_filt[7:0];   end
            3'd1: begin src_ch = cfg_src[7:4];   edg_ch = cfg_edge[3:2];   fil_ch = cfg_filt[15:8];  end
            3'd2: begin src_ch = cfg_src[11:8];  edg_ch = cfg_edge[5:4];   fil_ch = cfg_filt[23:16]; end
            3'd3: begin src_ch = cfg_src[15:12]; edg_ch = cfg_edge[7:6];   fil_ch = cfg_filt[31:24]; end
            3'd4: begin src_ch = cfg_src[19:16]; edg_ch = cfg_edge[9:8];   fil_ch = cfg_filt[39:32]; end
            3'd5: begin src_ch = cfg_src[23:20]; edg_ch = cfg_edge[11:10]; fil_ch = cfg_filt[47:40]; end
            3'd6: begin src_ch = cfg_src[27:24]; edg_ch = cfg_edge[13:12]; fil_ch = cfg_filt[55:48]; end
            default: begin src_ch = cfg_src[31:28]; edg_ch = cfg_edge[15:14]; fil_ch = cfg_filt[63:56]; end
        endcase
    end
    wire [7:0] m_lst = (estado == 2'd0) ? cmd_mask : mask_activa;
    wire       ult   = (ch == ch_ult);

    // ---- caracter y texto del paso
    reg  [7:0]  chr_v;       // caracter a escribir
    reg         chr_si;      // 0 = el paso no escribe (lista)
    always @* begin
        chr_si = 1'b1;
        case (usel)
            UC_CHDIG:  chr_v = 8'h31 + {5'd0, ch};                       // '1'..'8'
            UC_ERRDIG: chr_v = 8'h30 + {5'd0, err_n};
            UC_ALMBIT: chr_v = alm_in[3'd7 - ch] ? 8'h31 : 8'h30;
            UC_EDGE:   chr_v = (edg_ch == 2'b01) ? 8'h52 : (edg_ch == 2'b10) ? 8'h46 :
                               (edg_ch == 2'b11) ? 8'h42 : 8'h4F;        // R F B O
            UC_LCOMA:  begin chr_v = 8'h2C; chr_si = m_lst[ch] & ~lst_pri; end
            UC_LDIG:   begin chr_v = 8'h31 + {5'd0, ch}; chr_si = m_lst[ch]; end
            default:   chr_v = uarg[7:0];
        endcase
    end
    reg [16:0] txt_v;
    always @* begin
        case (usel)
            UT_ESTADO: case (estado)
                           2'd0:    txt_v = TXT_IDLE;
                           2'd1:    txt_v = TXT_ARM;
                           2'd2:    txt_v = TXT_CONT;
                           default: txt_v = TXT_FIN;
                       endcase
            UT_MODO:   txt_v = modo_manual ? TXT_MAN : TXT_AUTO;
            default:   txt_v = uarg;
        endcase
    end

    // ---- siguiente paso segun el flujo
    reg [6:0] npc;
    reg       ninc, nfin;
    always @* begin
        npc = pc + 7'd1; ninc = 1'b0; nfin = 1'b0;
        case (uf)
            UF_FIN:  nfin = 1'b1;
            UF_LULT: if (!ult)            begin npc = utgt; ninc = 1'b1; end
            UF_LMAX: if (ch != CH_MAX)    begin npc = utgt; ninc = 1'b1; end
            UF_L7:   if (ch != 3'd7)      begin npc = utgt; ninc = 1'b1; end
            UF_JMP:  npc = utgt;
            UF_FULT: if (ult) nfin = 1'b1; else begin npc = utgt; ninc = 1'b1; end
            default: ;
        endcase
    end

    // ---------------------------------------------------------------- aritmetica compartida
    wire [31:0] md_d;
    wire        md_bit, md_listo, md_err;
    wire        bcd_toma, bcd_listo;
    wire [3:0]  d_val;
    reg  [47:0] x_in;
    always @* begin
        case (usrc)
            US_RD:   x_in = {8'd0, rd_q};
            US_T:    x_in = t_snap;
            US_TF:   x_in = t_fin;
            US_REST: x_in = {16'd0, rest_ms_snap};
            US_WARN: x_in = {16'd0, warn_ms};
            US_CFG:  x_in = {40'd0, ucampo[0] ? fil_ch : {4'd0, src_ch}};
            US_FRN:  x_in = {16'd0, fr_n};
            default: x_in = {16'd0, md_d};
        endcase
    end
    wire es_t    = (usrc == US_T) || (usrc == US_TF);
    wire ld_num  = (e_st == E_LD) && (uk == UK_NUM);
    // T: t*10^T_MUL10 [/T_DIV]; frecuencia (udiv): N*10^F_MUL10 / M; otros: el valor tal cual
    wire [3:0] n_mul = es_t ? T_MUL10 : (udiv ? F_MUL10 : 4'd0);
    wire       n_div = es_t ? T_DIVIDE : udiv;

    mul_div_seq #(.XW(69)) u_md (
        .clk(clk), .rst(rst),
        .cargar_x(ld_num), .x_in(x_in),
        .cargar_d(((e_st == E_LD) && (uk == UK_RDM)) || (ld_num && T_DIVIDE && es_t)),
        .d_in((T_DIVIDE && uk != UK_RDM) ? T_DIV_C : rd_q[31:0]),
        .inicio(e_st == E_INI), .n_mul(n_mul), .dividir(n_div),
        .desplazar(bcd_toma), .bit_o(md_bit), .d_o(md_d),
        .listo(md_listo), .ocupado(), .err(md_err));

    bin2bcd_seq #(.ND(BCD_ND)) u_bcd (
        .clk(clk), .rst(rst), .inicio((e_st == E_MD) && md_listo),
        .bit_i(md_bit), .toma(bcd_toma), .listo(bcd_listo),
        .idx(d_idx), .digito(d_val));

    // ---- impresion de digitos (d_idx de BCD_ND-1 a 0)
    wire d_skip = !d_ini && (d_val == 4'd0) && (d_idx > {1'b0, num_dec});
    wire d_dot  = (num_dec != 4'd0) && (d_idx == {1'b0, num_dec} - 5'd1) && !d_pto;

    // ---- escritura en la FIFO TX (combinacional)
    always @* begin
        tx_wr = 1'b0;
        tx_d  = 8'h00;
        case (e_st)
            E_BANG: begin tx_wr = ~txf_llena; tx_d = 8'h21; end   // '!'
            E_SEQ:  if (uk == UK_CHR && chr_si) begin tx_wr = ~txf_llena; tx_d = chr_v; end
            E_TXW:  begin tx_wr = ~txf_llena; tx_d = rom_q; end
            E_DIG:  if (!d_skip) begin
                        tx_wr = ~txf_llena;
                        tx_d  = d_dot ? 8'h2E : {4'h3, d_val};
                    end
            default: ;
        endcase
    end

    // ---- tomas de mensajes espontaneos (prioridad: WARN, FIN, ALM, MODO)
    wire libre   = (e_st == E_IDLE);
    wire tk_warn = libre & p_warn;
    wire tk_fin  = libre & ~p_warn & p_fin;
    wire tk_alm  = libre & ~p_warn & ~p_fin & p_alm;
    wire tk_modo = libre & ~p_warn & ~p_fin & ~p_alm & p_modo;
    wire alm_nvo = |(alm_in & ~alm_ant);

    always @(posedge clk) begin
        if (rst) begin
            p_warn <= 1'b0; p_fin <= 1'b0; p_alm <= 1'b0; p_modo <= 1'b0;
            alm_ant <= 8'd0;
        end else begin
            alm_ant <= alm_in;
            p_warn  <= (p_warn & ~tk_warn) | evt_warn;
            p_fin   <= (p_fin  & ~tk_fin)  | evt_fin;
            p_alm   <= (p_alm  & ~tk_alm)  | alm_nvo;
            p_modo  <= (p_modo & ~tk_modo) | evt_modo;
        end
    end

    // ---- alarmas propias de la UART (se mantienen hasta ALM:CLR)
    wire ex_ok    = (e_st == E_EXEC) && (ex_err == 3'd0);
    wire ex_aclr  = ex_ok && (cmd_cod == CMD_ALM_CLR);
    wire ex_errp  = (e_st == E_EXEC) && (ex_err != 3'd0);
    always @(posedge clk) begin
        if (rst) alm_uart <= 8'd0;
        else if (ex_aclr) alm_uart <= 8'd0;
        else begin
            if (rx_ferr || (rx_val && rxf_llena)) alm_uart[2] <= 1'b1;
            if (ex_errp)                          alm_uart[3] <= 1'b1;
            if (txf_llena)                        alm_uart[4] <= 1'b1;
        end
    end

    // ---- avance de paso: pc, canal y estado
    task avanzar;
        begin
            pc <= npc;
            if (uclr)      ch <= 3'd0;
            else if (ninc) ch <= ch + 3'd1;
            e_st <= nfin ? E_FIN : E_FET;
        end
    endtask

    // ---- registros de configuracion: cada uno con su habilitacion (sin pasar por la FSM)
    wire cfg_def = rst || (ex_ok && cmd_cod == CMD_RST);
    wire [7:0] ch_sel = 8'd1 << ch_arg;
    integer i;
    always @(posedge clk) begin
        if (cfg_def) begin
            mask_r      <= 8'hFF;
            gate_ms     <= 32'd1000;
            gate_dly_ms <= 32'd0;
            warn_ms     <= 32'd0;
            fgate_r     <= 16'd1000;
            man_gate_ms <= 32'd0;
            src_r       <= SRC_DEF;
            edge_r      <= 16'h5555;
            filt_r      <= 64'd0;
        end else if (ex_ok) begin
            if (cmd_cod == CMD_START && a1_p) mask_r <= a1_mask;
            if (cmd_cod == CMD_GATE && a2_p)  mask_r <= a2_mask;
            if (cmd_cod == CMD_GATE)          gate_ms     <= a1_num;
            if (cmd_cod == CMD_GATE_DEL)      gate_dly_ms <= a1_num;
            if (cmd_cod == CMD_GATE_WARN)     warn_ms     <= a1_num;
            if (cmd_cod == CMD_GATE_MAN)      man_gate_ms <= a1_num;
            if (cmd_cod == CMD_FREQ_GATE)     fgate_r     <= a1_num[15:0];
            for (i = 0; i < 8; i = i + 1)
                if (ch_sel[i]) begin
                    if (cmd_cod == CMD_CH_EDGE) edge_r[i*2 +: 2] <= e2_cod;
                    if (cmd_cod == CMD_CH_SRC)  src_r[i*4 +: 4]  <= a2_num[3:0];
                    if (cmd_cod == CMD_CH_FILT) filt_r[i*8 +: 8] <= a2_num;
                end
        end
    end

    always @(posedge clk)
        if ((e_st == E_LD) && (uk == UK_RDN)) fr_n <= rd_q[31:0];

    // ---- lectura del nucleo: registro de entrada y comparaciones registradas
    localparam [2:0] ESP_N = RD_LAT + 1;   // E_SEQ + ESP_N ciclos en E_ESP -> E_LD
    always @(posedge clk) begin
        rd_q   <= rd_dato;
        m_dist <= (rd_q[31:0] != md_d);
        m_cero <= (md_d == 32'd0);
    end

    always @(posedge clk) begin
        cmd_start <= 1'b0;
        cmd_gate  <= 1'b0;
        cmd_stop  <= 1'b0;
        cmd_clr   <= 1'b0;
        alm_clr   <= 1'b0;
        err_cmd   <= 1'b0;
        if (rst) begin
            e_st <= E_IDLE; pc <= UP_OK; val_n <= 1'b0; ch <= 3'd0; ch_ult <= CH_MAX;
            es_cmd <= 1'b0; lst_pri <= 1'b1; err_n <= 3'd0;
            d_idx <= 5'd0; d_ini <= 1'b0; d_pto <= 1'b0; esp_n <= 3'd0;
            pp_start <= 1'b0; pp_gate <= 1'b0; pp_stop <= 1'b0; pp_clr <= 1'b0; pp_aclr <= 1'b0;
            txt_a <= 9'd0; txt_n <= 8'd0;
        end else begin
            case (e_st)
                E_IDLE: begin
                    ch <= 3'd0; ch_ult <= CH_MAX; lst_pri <= 1'b1;
                    if (tk_warn || tk_fin || tk_alm || tk_modo) begin
                        es_cmd <= 1'b0;
                        pc     <= tk_warn ? UP_WARN : tk_fin ? UP_FIN : tk_alm ? UP_ALM : UP_MODO;
                        e_st   <= E_BANG;
                    end else if (cmd_pend) begin
                        es_cmd <= 1'b1;
                        val_n  <= 1'b1;
                        e_st   <= E_VAL;
                    end
                end

                E_VAL: begin                // ex_err y cmd_cod registrados
                    val_n <= 1'b0;
                    if (!val_n) e_st <= E_EXEC;
                end

                E_EXEC: begin
                    e_st <= E_PUL1;
                    if (ex_err != 3'd0) begin
                        pc      <= UP_ERR;
                        err_n   <= ex_err;
                        err_cmd <= 1'b1;
                    end else begin
                        pc <= UP_OK;
                        case (cmd_cod)
                            CMD_IDN:   pc <= UP_IDN;
                            CMD_RST:   begin pp_stop <= 1'b1; pp_clr <= 1'b1; end
                            CMD_HELP:  pc <= UP_HELP;
                            CMD_STAT:  pc <= UP_STAT;
                            CMD_START: pp_start <= 1'b1;
                            CMD_STOP:  pp_stop  <= 1'b1;
                            CMD_CLR:   pp_clr   <= 1'b1;
                            CMD_GATE:  pp_gate  <= 1'b1;
                            CMD_COUNT, CMD_FINAL, CMD_FREQ: begin
                                pc <= (cmd_cod == CMD_COUNT) ? UP_CNT :
                                      (cmd_cod == CMD_FINAL) ? UP_FIN : UP_FRQ;
                                if (a1_p) begin
                                    ch     <= ch_arg;
                                    ch_ult <= ch_arg;
                                end
                            end
                            CMD_CH_Q: begin
                                pc <= UP_CH;
                                ch <= ch_arg;
                            end
                            CMD_ALM:     pc      <= UP_ALM;
                            CMD_ALM_CLR: pp_aclr <= 1'b1;
                            default: ;
                        endcase
                    end
                end

                E_PUL1: begin
                    cmd_start <= pp_start;
                    cmd_gate  <= pp_gate;
                    cmd_stop  <= pp_stop;
                    alm_clr   <= pp_aclr;
                    e_st      <= E_PUL2;
                end

                E_PUL2: begin
                    cmd_clr  <= pp_clr;     // despues de STOP (para *RST)
                    pp_start <= 1'b0; pp_gate <= 1'b0; pp_stop <= 1'b0;
                    pp_clr   <= 1'b0; pp_aclr <= 1'b0;
                    e_st     <= E_SEQ;      // uq ya es micro[pc]
                end

                E_BANG: if (tx_wr) e_st <= E_FET;

                E_FET:  e_st <= E_FET2;     // espera a que uq sea micro[pc] (2 ciclos)
                E_FET2: e_st <= E_SEQ;

                E_SEQ: begin
                    case (uk)
                        UK_NOP: avanzar;
                        UK_CHR: if (!chr_si) avanzar;
                                else if (tx_wr) begin
                                    if (usel == UC_LDIG) lst_pri <= 1'b0;
                                    avanzar;
                                end
                        UK_TXT: begin
                            txt_a <= txt_v[16:8];
                            txt_n <= txt_v[7:0];
                            e_st  <= E_TXR;
                        end
                        UK_RDM: if (!frq_ok[ch]) begin pc <= utgt; e_st <= E_FET; end
                                else begin esp_n <= ESP_N; e_st <= E_ESP; end
                        default: begin esp_n <= ESP_N; e_st <= E_ESP; end   // NUM, RDN, CHK
                    endcase
                end

                E_TXR:  e_st <= E_TXR2;     // rom_q tarda 2 ciclos
                E_TXR2: e_st <= E_TXW;

                E_TXW: if (tx_wr) begin
                    txt_a <= txt_a + 9'd1;
                    txt_n <= txt_n - 8'd1;
                    if (txt_n == 8'd1) avanzar;
                    else e_st <= E_TXR;
                end

                E_ESP: begin                // espera rd_q (RD_LAT + 1) y m_dist (+1)
                    esp_n <= esp_n - 3'd1;
                    if (esp_n == 3'd1) e_st <= E_LD;
                end

                E_LD: begin
                    case (uk)
                        UK_NUM: e_st <= E_INI;          // X se carga en este ciclo
                        UK_CHK: begin
                            e_st <= E_FET;
                            if (m_dist)      pc <= pc - 7'd2;   // cambio de ventana: releer
                            else if (m_cero) pc <= utgt;        // M = 0: NAN
                            else                       pc <= pc + 7'd1;
                        end
                        default: avanzar;               // RDM: D, RDN: fr_n, cargados en este ciclo
                    endcase
                end

                E_INI: e_st <= E_MD;

                E_MD: if (md_listo) e_st <= E_NUM;

                E_NUM: if (bcd_listo) begin
                    d_idx <= BCD_ND - 1;
                    d_ini <= 1'b0;
                    d_pto <= 1'b0;
                    e_st  <= E_DIG0;
                end

                E_DIG0: e_st <= E_DIG;      // d_val (registrado) es el digito d_idx

                E_DIG: begin
                    if (d_skip) begin
                        d_idx <= d_idx - 5'd1;
                        e_st  <= E_DIG0;
                    end else if (tx_wr) begin
                        if (d_dot) d_pto <= 1'b1;
                        else begin
                            d_ini <= 1'b1;
                            if (d_idx == 5'd0) avanzar;
                            else begin
                                d_idx <= d_idx - 5'd1;
                                e_st  <= E_DIG0;
                            end
                        end
                    end
                end

                E_FIN: e_st <= E_IDLE;

                default: e_st <= E_IDLE;
            endcase
        end
    end
endmodule
