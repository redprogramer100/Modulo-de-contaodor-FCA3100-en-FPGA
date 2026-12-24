// ============================================================================
// lcd_estado: LCD 1602 (HD44780) por I2C (PCF8574) con el estado del contador
// (especificacion sec. 11.9). Sale de prueba_lcd/ (probado en la placa), sin
// la busqueda de direccion: la direccion es el parametro LCD_ADDR.
//
//   Linea 1: "MAN CONT 12345.6"  modo (MAN/AUT), estado (IDLE/ARM /CONT/FIN ),
//            t_snap en s: hasta 99999,9 s con 1 decimal (nnnnn.n); desde
//            100000 s en segundos enteros con 7 digitos. Ceros a la izquierda
//            como espacios.
//   Linea 2: "C1=      1234567"  canal y conteo (campo snap del puerto de
//            lectura), 13 digitos alineados a la derecha.
//
// Funcionamiento:
//   - Al encender espera 60 ms e inicializa el HD44780 en 4 bits (3,3,3,2,
//     28, 0C, 06, 01). Mapeo del PCF8574: P0=RS P1=RW P2=EN P3=luz P4..P7=D4..D7.
//     Cada medio byte son 2 escrituras I2C (EN=1 y EN=0).
//   - Cada 200 ms (tick_1ms) refresca las 32 posiciones: elige el canal, pide
//     un snap propio (lcd_snap) solo con ocupado = 0, lee rd_dato (campo 0)
//     del canal y t_snap, y los convierte a BCD (conversor dedicado, 1 bit de
//     48 cada ND+1 ciclos, digito por digito en un registro que rota).
//   - Si ocupado sube entre el snap y la captura (RD_LAT+1 ciclos despues), la
//     lectura se descarta y se vuelve a pedir el snap cuando ocupado baja.
//   - El canal recorre mask_activa (bits < NUM_CH) y cambia cada 2 s. Si el
//     canal mostrado sale de la mascara, salta al siguiente enseguida. Mascara
//     vacia: C1.
//   - Ante un NACK espera 1 s y repite la inicializacion (sin alarma).
//
// Puertos:
//   clk, rst          reloj y reset sincrono
//   tick_1ms          pulso de 1 ms (del nucleo)
//   ocupado           del interprete: 1 = el LCD no pide snap ni lee
//   estado, modo_manual, mask_activa, t_snap, rd_dato   del nucleo
//   lcd_snap          pulso de 1 ciclo, registrado (el top hace OR con el de la UART)
//   rd_canal, rd_campo  direccion del puerto de lectura (campo siempre 0)
//   sda_i             SDA leida del pin (asincrona: pasa por 2 FF)
//   scl_low, sda_low  1 = tirar la linea a 0 (colector abierto)
//   lcd_ok            1 = el ultimo refresco termino sin NACK
//
// Latencia: captura RD_LAT+1 ciclos despues de lcd_snap; conversion BCD
//   48*(ND+1) ciclos (768 con ND = 15); refresco ~27 ms a 100 MHz
//   (136 escrituras I2C de ~200 us).
// I2C: SCL de unos 100 kHz, cuarto de bit = CLK_HZ/400000 ciclos (minimo 1).
// ============================================================================
module lcd_estado #(
    parameter CLK_HZ   = 100_000_000,   // potencia de 10 (como en contador_top)
    parameter NUM_CH   = 4,
    parameter RD_LAT   = 2,             // latencia de rd_dato del nucleo
    parameter [6:0] LCD_ADDR = 7'h27
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        tick_1ms,
    input  wire        ocupado,
    input  wire [1:0]  estado,
    input  wire        modo_manual,
    input  wire [7:0]  mask_activa,
    input  wire [47:0] t_snap,
    input  wire [39:0] rd_dato,
    output reg         lcd_snap,
    output wire [2:0]  rd_canal,
    output wire [1:0]  rd_campo,
    input  wire        sda_i,
    output wire        scl_low,
    output wire        sda_low,
    output reg         lcd_ok
);

    // ------------------------------------------------------------ constantes
    function integer log10_exacto;
        input integer v;
        integer p, e;
        begin
            log10_exacto = 1;
            p = 10;
            for (e = 1; e <= 9; e = e + 1) begin
                if (v == p) log10_exacto = e;
                p = p * 10;
            end
        end
    endfunction

    localparam integer L   = log10_exacto(CLK_HZ);   // digito de las unidades de segundo
    localparam integer ND  = (L + 7 > 15) ? (L + 7) : 15;   // digitos BCD (48 b: 15)
    localparam integer BW  = 4 * ND;
    // digitos que se descartan antes del primero que se muestra
    // (constantes de 32 bits recortadas con [n:0] para no generar avisos de truncamiento)
    localparam [31:0]  DR_N  = ND - L - 5;   // linea 1, nnnnn.n
    localparam [31:0]  DR_G  = ND - L - 7;   // linea 1, nnnnnnn
    localparam [31:0]  DR_C  = ND - 13;      // linea 2
    localparam [31:0]  ND32  = ND;
    localparam [31:0]  RDC32 = RD_LAT + 1;   // ciclo de la captura (desde lcd_snap)
    localparam [31:0]  CHU32 = NUM_CH - 1;
    localparam [3:0]   DR_N4 = DR_N[3:0];
    localparam [3:0]   DR_G4 = DR_G[3:0];
    localparam [3:0]   DR_C4 = DR_C[3:0];
    localparam [4:0]   ND5   = ND32[4:0];
    localparam [2:0]   RDC_F = RDC32[2:0];
    localparam [8:0]   M_CH9 = (9'd1 << NUM_CH) - 9'd1;
    localparam [2:0]   CH_U  = CHU32[2:0];

    localparam integer DIV_C = CLK_HZ / 400_000;
    localparam integer DIV   = (DIV_C < 1) ? 1 : DIV_C;

    assign rd_campo = 2'd0;

    // ------------------------------------------------------------ I2C
    reg  [1:0] sda_s /* synthesis preserve */;
    always @(posedge clk) sda_s <= {sda_s[0], sda_i};

    reg        go;
    wire [7:0] dato_tx;          // estable desde S_TX hasta que lcd_i2c lo carga con go
    wire       busy, nack;
    lcd_i2c #(.DIV(DIV)) u_i2c (
        .clk(clk), .rst(rst), .go(go), .addr(LCD_ADDR), .dato(dato_tx),
        .sda_in(sda_s[1]), .busy(busy), .nack(nack),
        .scl_low(scl_low), .sda_low(sda_low));

    // ------------------------------------------------------------ tiempos
    reg  [7:0]  ref_ms;      // 0..199
    reg         ref_pend;    // toca refrescar
    reg  [3:0]  n_ref;       // 0..9: 10 periodos de 200 ms = 2 s
    reg         cambiar;     // toca cambiar de canal

    // ------------------------------------------------------------ inicio HD44780
    // {solo medio byte, byte, espera en ms despues}
    function [12:0] f_ini;
        input [2:0] i;
        case (i)
            3'd0:    f_ini = {1'b1, 8'h30, 4'd6};
            3'd1:    f_ini = {1'b1, 8'h30, 4'd2};
            3'd2:    f_ini = {1'b1, 8'h30, 4'd2};
            3'd3:    f_ini = {1'b1, 8'h20, 4'd2};
            3'd4:    f_ini = {1'b0, 8'h28, 4'd0};   // 4 bits, 2 lineas
            3'd5:    f_ini = {1'b0, 8'h0C, 4'd0};   // pantalla on, sin cursor
            3'd6:    f_ini = {1'b0, 8'h06, 4'd0};   // avance a la derecha
            default: f_ini = {1'b0, 8'h01, 4'd3};   // borrar (1,52 ms)
        endcase
    endfunction

    // ------------------------------------------------------------ registros
    localparam [3:0] S_ESP  = 4'd0,  S_INI  = 4'd1,  S_INID = 4'd2,  S_TX   = 4'd3,
                     S_TXW1 = 4'd4,  S_TXW2 = 4'd5,  S_ERR  = 4'd6,  S_REP  = 4'd7,
                     S_CAN  = 4'd8,  S_SNAP = 4'd9,  S_RD   = 4'd10, S_CONV = 4'd11,
                     S_FMT  = 4'd12, S_DROP = 4'd13, S_CHAR = 4'd14, S_SIG  = 4'd15;

    reg [3:0]    st, st_ret, st_esp;
    reg [9:0]    esp_ms;
    reg [2:0]    ini_i;
    reg [7:0]    byte_r;
    reg          rs_r, solo_nib;
    reg [1:0]    k;
    reg          linea;
    reg [4:0]    pos;          // 0 = direccion de la linea, 1..16 = caracteres
    reg [2:0]    canal;
    reg [2:0]    rdc;
    reg [BW-1:0] bcd;
    reg [47:0]   bin;
    reg [39:0]   cnt_r;
    reg [5:0]    bit_i;
    reg [4:0]    dig_i;
    reg [3:0]    drop_n;
    reg          big, nz, gasta;
    reg          man_r;
    reg [1:0]    est_r;

    assign rd_canal = canal;

    wire [12:0] ini_v    = f_ini(ini_i);
    wire [7:0]  mask_m   = mask_activa & M_CH9[7:0];
    wire [3:0]  dtop     = bcd[BW-1 -: 4];
    wire [3:0]  dadj     = (dtop >= 4'd5) ? (dtop + 4'd3) : dtop;
    wire [3:0]  nib      = k[1] ? byte_r[3:0] : byte_r[7:4];
    assign dato_tx = {nib, 1'b1, ~k[0], 1'b0, rs_r};   // luz, EN, RW=0, RS
    wire        big_c    = |bcd[BW-1 : 4*(L+5)];
    wire [2:0]  canal_s  = (canal == CH_U) ? 3'd0 : (canal + 3'd1);
    wire        bin_in   = (bit_i[5:3] == 3'd0) ? 1'b0 : cnt_r[39];

    // ---- caracter de la posicion pos (columna c = pos - 1)
    wire [3:0] c = pos[3:0] - 4'd1;
    reg  [7:0] chr;
    reg        es_dig, es_uni;
    always @* begin
        chr    = 8'h20;
        es_dig = 1'b0;
        es_uni = 1'b0;
        if (!linea) begin
            case (c)
                4'd0: chr = man_r ? "M" : "A";
                4'd1: chr = man_r ? "A" : "U";
                4'd2: chr = man_r ? "N" : "T";
                4'd4: case (est_r) 2'd0: chr = "I"; 2'd1: chr = "A"; 2'd2: chr = "C"; default: chr = "F"; endcase
                4'd5: case (est_r) 2'd0: chr = "D"; 2'd1: chr = "R"; 2'd2: chr = "O"; default: chr = "I"; endcase
                4'd6: case (est_r) 2'd0: chr = "L"; 2'd1: chr = "M"; 2'd2: chr = "N"; default: chr = "N"; endcase
                4'd7: case (est_r) 2'd0: chr = "E"; 2'd2: chr = "T"; default: chr = " "; endcase
                4'd9, 4'd10, 4'd11, 4'd12: es_dig = 1'b1;
                4'd13: begin es_dig = 1'b1; es_uni = ~big; end
                4'd14: if (big) es_dig = 1'b1; else chr = ".";
                4'd15: begin es_dig = 1'b1; es_uni = 1'b1; end
                default: chr = " ";
            endcase
        end else begin
            case (c)
                4'd0:    chr = "C";
                4'd1:    chr = 8'h31 + {5'd0, canal};
                4'd2:    chr = "=";
                4'd15:   begin es_dig = 1'b1; es_uni = 1'b1; end
                default: es_dig = 1'b1;
            endcase
        end
        if (es_dig)
            chr = (dtop == 4'd0 && !nz && !es_uni) ? 8'h20 : {4'h3, dtop};
    end

    // ------------------------------------------------------------ maquina
    always @(posedge clk) begin
        go       <= 1'b0;
        lcd_snap <= 1'b0;
        if (rst) begin
            st <= S_ESP; st_esp <= S_INI; st_ret <= S_REP; esp_ms <= 10'd60;
            ini_i <= 3'd0; k <= 2'd0; linea <= 1'b0; pos <= 5'd0; canal <= 3'd0;
            rdc <= 3'd0; bit_i <= 6'd0; dig_i <= 5'd0; drop_n <= 4'd0;
            big <= 1'b0; nz <= 1'b0; gasta <= 1'b0; man_r <= 1'b0; est_r <= 2'd0;
            byte_r <= 8'd0; rs_r <= 1'b0; solo_nib <= 1'b0;
            ref_ms <= 8'd0; ref_pend <= 1'b0; n_ref <= 4'd0; cambiar <= 1'b0;
            lcd_ok <= 1'b0;
        end else begin
            // bases de 200 ms y 2 s
            if (tick_1ms) begin
                if (ref_ms == 8'd199) begin
                    ref_ms   <= 8'd0;
                    ref_pend <= 1'b1;
                    if (n_ref == 4'd9) begin n_ref <= 4'd0; cambiar <= 1'b1; end
                    else n_ref <= n_ref + 4'd1;
                end else
                    ref_ms <= ref_ms + 8'd1;
            end

            case (st)
                S_ESP: if (tick_1ms) begin
                    if (esp_ms <= 10'd1) st <= st_esp;
                    else esp_ms <= esp_ms - 10'd1;
                end

                // ---- inicializacion
                S_INI: begin
                    solo_nib <= ini_v[12];
                    byte_r   <= ini_v[11:4];
                    rs_r     <= 1'b0;
                    k        <= 2'd0;
                    st_ret   <= S_INID;
                    st       <= S_TX;
                end
                S_INID: begin
                    ini_i <= ini_i + 3'd1;
                    if (ini_v[3:0] != 4'd0) begin
                        esp_ms <= {6'd0, ini_v[3:0]};
                        st_esp <= (ini_i == 3'd7) ? S_REP : S_INI;
                        st     <= S_ESP;
                    end else
                        st <= (ini_i == 3'd7) ? S_REP : S_INI;
                end

                // ---- un byte (o medio): 2 o 4 escrituras de 1 byte en el PCF8574
                S_TX: begin
                    go <= 1'b1;
                    st <= S_TXW1;
                end
                S_TXW1: st <= S_TXW2;                    // busy sube un ciclo despues de go
                S_TXW2: if (!busy) begin
                    if (nack)                                 st <= S_ERR;
                    else if ((solo_nib && k == 2'd1) || k == 2'd3) st <= st_ret;
                    else begin k <= k + 2'd1; st <= S_TX; end
                end
                S_ERR: begin                             // sin respuesta: 1 s y otra vez
                    lcd_ok <= 1'b0;
                    ini_i  <= 3'd0;
                    esp_ms <= 10'd1000;
                    st_esp <= S_INI;
                    st     <= S_ESP;
                end

                // ---- refresco
                S_REP: if (ref_pend) begin
                    ref_pend <= 1'b0;
                    st       <= S_CAN;
                end
                S_CAN: begin                             // canal de la linea 2
                    if (mask_m == 8'd0) begin
                        canal <= 3'd0; cambiar <= 1'b0; st <= S_SNAP;
                    end else if (cambiar || !mask_m[canal]) begin
                        canal <= canal_s; cambiar <= 1'b0;
                    end else
                        st <= S_SNAP;
                end
                S_SNAP: if (!ocupado) begin              // pedir el snap solo con ocupado = 0
                    lcd_snap <= 1'b1;
                    rdc      <= 3'd0;
                    st       <= S_RD;
                end
                S_RD: begin                              // esperar rd_dato sin ocupado en medio
                    if (ocupado)
                        st <= S_SNAP;
                    else if (rdc == RDC_F) begin
                        bin   <= t_snap;
                        cnt_r <= rd_dato;
                        man_r <= modo_manual;
                        est_r <= estado;
                        bcd   <= {BW{1'b0}};
                        bit_i <= 6'd0;
                        dig_i <= 5'd0;
                        linea <= 1'b0;
                        st    <= S_CONV;
                    end else
                        rdc <= rdc + 3'd1;
                end

                // ---- binario a BCD: por cada bit, ND rotaciones con ajuste (+3 si >= 5)
                // y un desplazamiento de {bcd, bin, cnt_r}
                S_CONV: begin
                    if (dig_i != ND5) begin
                        bcd   <= {bcd[BW-5:0], dadj};
                        dig_i <= dig_i + 5'd1;
                    end else begin
                        bcd   <= {bcd[BW-2:0], bin[47]};
                        bin   <= {bin[46:0], bin_in};
                        if (bit_i[5:3] != 3'd0) cnt_r <= {cnt_r[38:0], 1'b0};
                        dig_i <= 5'd0;
                        bit_i <= bit_i + 6'd1;
                        if (bit_i == 6'd47) st <= S_FMT;
                    end
                end
                S_FMT: begin
                    if (!linea) big <= big_c;
                    drop_n <= linea ? DR_C4 : (big_c ? DR_G4 : DR_N4);
                    nz     <= 1'b0;
                    pos    <= 5'd0;
                    st     <= S_DROP;
                end
                S_DROP: begin                            // descartar los digitos de arriba
                    if (drop_n != 4'd0) begin
                        bcd    <= {bcd[BW-5:0], dtop};
                        drop_n <= drop_n - 4'd1;
                    end else
                        st <= S_CHAR;
                end
                S_CHAR: begin
                    byte_r   <= (pos == 5'd0) ? (linea ? 8'hC0 : 8'h80) : chr;
                    rs_r     <= (pos != 5'd0);
                    solo_nib <= 1'b0;
                    k        <= 2'd0;
                    gasta    <= (pos != 5'd0) && es_dig;
                    if (pos != 5'd0 && es_dig && (dtop != 4'd0 || es_uni)) nz <= 1'b1;
                    st_ret   <= S_SIG;
                    st       <= S_TX;
                end
                S_SIG: begin
                    if (gasta) bcd <= {bcd[BW-5:0], dtop};   // siguiente digito
                    if (pos == 5'd16) begin
                        if (!linea) begin                   // linea 2: convertir el conteo
                            linea <= 1'b1;
                            bcd   <= {BW{1'b0}};
                            bit_i <= 6'd0;
                            dig_i <= 5'd0;
                            st    <= S_CONV;
                        end else begin
                            lcd_ok <= 1'b1;
                            st     <= S_REP;
                        end
                    end else begin
                        pos <= pos + 5'd1;
                        st  <= S_CHAR;
                    end
                end

                default: st <= S_REP;
            endcase
        end
    end

endmodule

// ============================================================================
// lcd_i2c: escritura I2C de un byte: START, direccion+W, ACK, dato, ACK, STOP
// (de prueba_lcd/i2c_wr, con reset sincrono). Cada bit son 4 fases de DIV
// ciclos (SCL = CLK_HZ / (4*DIV)). Colector abierto: scl_low / sda_low = 1
// tiran la linea a 0. nack = 1 si algun ACK llego en 1 (se borra con go).
// Latencia: busy sube 1 ciclo despues de go; dura ~80*DIV ciclos.
// ============================================================================
module lcd_i2c #(
    parameter integer DIV = 250
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       go,
    input  wire [6:0] addr,
    input  wire [7:0] dato,
    input  wire       sda_in,
    output wire       busy,
    output reg        nack,
    output reg        scl_low,
    output reg        sda_low
);
    function integer ancho;                  // bits para contar 0..v
        input integer v;
        integer n;
        begin
            ancho = 1;
            for (n = 1; n < 31; n = n + 1)
                if ((v >> n) != 0) ancho = n + 1;
        end
    endfunction
    localparam integer   TW     = ancho(DIV - 1);
    localparam [31:0]    DIVM32 = DIV - 1;
    localparam [TW-1:0]  DIV_M1 = DIVM32[TW-1:0];
    reg  [TW-1:0] tdiv;
    wire          tick = (tdiv == DIV_M1);
    reg  [1:0]  st, ph;
    reg  [4:0]  idx;
    reg  [17:0] sh;
    assign busy = (st != 2'd0);

    always @(posedge clk) begin
        if (rst) begin
            tdiv <= {TW{1'b0}}; st <= 2'd0; ph <= 2'd0; idx <= 5'd0;
            sh <= {18{1'b1}}; nack <= 1'b0; scl_low <= 1'b0; sda_low <= 1'b0;
        end else begin
            tdiv <= tick ? {TW{1'b0}} : tdiv + 1'b1;
            if (st == 2'd0) begin
                scl_low <= 1'b0; sda_low <= 1'b0;
                if (go) begin
                    st <= 2'd1; ph <= 2'd0; idx <= 5'd0; nack <= 1'b0;
                    sh <= {addr, 1'b0, 1'b1, dato, 1'b1};
                end
            end else if (tick) begin
                ph <= ph + 2'd1;
                case (st)
                2'd1: begin                                    // START
                    if (ph == 2'd0) sda_low <= 1'b1;
                    if (ph == 2'd1) begin scl_low <= 1'b1; st <= 2'd2; ph <= 2'd0; end
                end
                2'd2: case (ph)                                // 18 bits (con los 2 ACK)
                    2'd0: sda_low <= ~sh[17];
                    2'd1: scl_low <= 1'b0;
                    2'd2: if ((idx == 5'd8 || idx == 5'd17) && sda_in) nack <= 1'b1;
                    default: begin
                        scl_low <= 1'b1;
                        sh <= {sh[16:0], 1'b1};
                        if (idx == 5'd17) st <= 2'd3; else idx <= idx + 5'd1;
                    end
                endcase
                default: case (ph)                             // STOP
                    2'd0: sda_low <= 1'b1;
                    2'd1: scl_low <= 1'b0;
                    2'd2: sda_low <= 1'b0;
                    default: st <= 2'd0;
                endcase
                endcase
            end
        end
    end
endmodule
