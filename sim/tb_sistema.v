// ============================================================================
// tb_sistema: banco autoverificable del sistema completo (contador_top).
// Solo usa los puertos de contador_top y la UART (excepto el caso J, desborde,
// que deposita un valor en un contador interno con force/release).
//
// Parametros reducidos (compilar con +define+SIMULACION):
//   CLK_HZ = 1 MHz (reloj del banco de 1000 ns: 1 ms = 1000 ciclos),
//   BAUD = 50000 (20 ciclos por bit; la UART necesita 16*BAUD < CLK_HZ),
//   DEB_MS = 2, LARGO_MS = 30, LAMP_MS = 5.
//   T_MUL10 / F_MUL10 los deriva contador_top de CLK_HZ (1 MHz:
//   T[ns] = t*10^3, f[mHz] = N*10^9/M); el banco no usa defparam.
//
// Generadores (nivel muestreado en el flanco de reloj e; cambian en el flanco
// de bajada anterior): in[i] = 1 si x = e - fase_i >= 0 y (x mod P) < H.
//   in0 P=8 (125 kHz)  in1 P=25  in2 P=10  in3 P=7,3 (10x mod 73 < 30)
//   in4 P=50 con un glitch de 2 ciclos   in6 P=13   in10 P=7
//   in5, in7, in8, in9, in11 sin senal. Fases al azar (semilla fija).
//
// Formula de conteo (espec. sec. 2 + desviaciones de seguimiento.md):
//   E = flanco de reloj en que s1 ve el nivel nuevo; el contador suma en el
//   4.o flanco (E+3). G = flanco en que la compuerta se abre (gate_en = 1).
//   t cuenta los flancos G+1, G+2, ...; snap en el flanco S captura t = S-1-G
//   y los contadores sumados hasta S-1. Por lo tanto, con T = t (de la misma
//   respuesta):  Cn = #{flancos de la entrada con G-2 <= E <= G+T-3}
//   (ventana de T ciclos, desplazada LAT = 3 ciclos). Lo mismo al cerrar
//   (STOP, fin de compuerta, boton FINAL) con T = t_fin. Tolerancia +-0.
//   G se mide en el puerto: es el flanco en que el LED CONTANDO se enciende
//   (estado = CONT un ciclo antes de abrir; LED registrado 1 ciclo).
//   Ademas se comprueba la coherencia pura: existe una sola ventana A..A+T-1
//   que explica a la vez todos los canales (independiente de G).
// ============================================================================
`timescale 1ns/1ps
module tb_sistema;
    localparam integer CLK_HZ   = 1_000_000;
    localparam real    TCLK     = 1.0e9 / CLK_HZ;   // ns
    localparam integer BAUD     = 50_000;
    localparam real    TBIT     = 1.0e9 / BAUD;     // ns
    localparam integer CPMS     = CLK_HZ / 1000;    // ciclos por ms
    localparam integer DEB_MS   = 2;
    localparam integer LARGO_MS = 30;
    localparam integer LAMP_MS  = 5;
    localparam integer BAUD_CIC = CLK_HZ / BAUD;  // ciclos por bit

    // ------------------------------------------------------------ reloj
    reg clk = 1'b0;
    always #(TCLK / 2) clk = ~clk;
    integer cyc = 0;                  // numero del ultimo flanco de subida
    always @(posedge clk) cyc <= cyc + 1;

    // ------------------------------------------------------------ puertos
    reg  [11:0] in_i = 12'd0;
    reg         rx_pc = 1'b1, rx_esp = 1'b1;
    wire        tx_pc, tx_esp;
    wire        led_contando_n, led_error_n, led_sin_contar_n, led_manual_n, led_auto_n;
    reg         sel = 1'b1;           // 1 = automatico (SEL_MANUAL_NIVEL = 0)
    reg         b_ini = 1'b1, b_fin = 1'b1, b_rst = 1'b1;
    wire        lcd_sda, lcd_scl;

    contador_top #(
        .CLK_HZ(CLK_HZ), .NUM_CH(4), .BAUD(BAUD), .SEL_MANUAL_NIVEL(0),
        .DEB_MS(DEB_MS), .LARGO_MS(LARGO_MS), .LAMP_MS(LAMP_MS), .USAR_LED_AUTO(1), .USAR_ESP32(1)
    ) dut (
        .clk50_i(clk), .in_i(in_i),
        .uart_rx_pc_i(rx_pc), .uart_tx_pc_o(tx_pc),
        .uart_tx_esp_o(tx_esp), .uart_rx_esp_i(rx_esp),
        .led_contando_n(led_contando_n), .led_error_n(led_error_n),
        .led_sin_contar_n(led_sin_contar_n), .led_manual_n(led_manual_n),
        .led_auto_n(led_auto_n),
        .sw_selector_i(sel), .btn_inicio_n(b_ini), .btn_final_n(b_fin), .btn_reset_n(b_rst),
        .lcd_sda_io(lcd_sda), .lcd_scl_io(lcd_scl)
    );

    // ------------------------------------------------------- generadores
    integer tipo [0:11];    // 0 sin senal, 1 periodica, 2 P=7,3, 3 con glitch
    integer per  [0:11];
    integer alto [0:11];
    integer fase [0:11];
    integer semilla = 20261222;
    integer gi;

    function nivel(input integer i, input integer e);
        integer x;
        begin
            x = e - fase[i];
            if (x < 0) nivel = 1'b0;
            else case (tipo[i])
                1: nivel = ((x % per[i]) < alto[i]);
                2: nivel = (((x * 10) % 73) < 30);
                3: begin x = x % 50; nivel = (x < 25) || (x == 35) || (x == 36); end
                default: nivel = 1'b0;
            endcase
        end
    endfunction

    function integer cle(input integer x, input integer f, input integer p);
        cle = (x < f) ? 0 : (x - f) / p + 1;
    endfunction

    // flancos de la entrada i con E en [a, b]; modo 1 subida, 2 bajada, 3 ambos
    function integer flancos(input integer i, input integer a, input integer b, input integer modo);
        integer e, n;
        begin
            n = 0;
            if (b >= a && tipo[i] == 1) begin
                if (modo & 1) n = n + cle(b, fase[i], per[i]) - cle(a - 1, fase[i], per[i]);
                if (modo & 2) n = n + cle(b, fase[i] + alto[i], per[i]) - cle(a - 1, fase[i] + alto[i], per[i]);
            end else if (b >= a && tipo[i] != 0) begin
                for (e = a; e <= b; e = e + 1) begin
                    if ((modo & 1) &&  nivel(i, e) && !nivel(i, e - 1)) n = n + 1;
                    if ((modo & 2) && !nivel(i, e) &&  nivel(i, e - 1)) n = n + 1;
                end
            end
            flancos = n;
        end
    endfunction

    initial begin
        for (gi = 0; gi < 12; gi = gi + 1) begin
            tipo[gi] = 0; per[gi] = 1; alto[gi] = 0; fase[gi] = 0;
        end
        tipo[1]  = 1; per[1]  = 8;  alto[1]  = 4;   // fuentes por defecto CH1=1, CH2=3 (sec. 11.10)
        tipo[0]  = 1; per[0]  = 25; alto[0]  = 12;
        tipo[3]  = 1; per[3]  = 10; alto[3]  = 5;
        tipo[2]  = 2; per[2]  = 8;
        tipo[4]  = 3; per[4]  = 50;
        tipo[6]  = 1; per[6]  = 13; alto[6]  = 6;
        tipo[10] = 1; per[10] = 7;  alto[10] = 3;
        for (gi = 0; gi < 12; gi = gi + 1)
            if (tipo[gi] != 0) fase[gi] = 100 + ($random(semilla) & 32'h7FFF_FFFF) % per[gi];
        $display("fases: in0=%0d in1=%0d in2=%0d in3=%0d in4=%0d in6=%0d in10=%0d",
                 fase[0], fase[1], fase[2], fase[3], fase[4], fase[6], fase[10]);
    end

    integer gj;
    always @(negedge clk)
        for (gj = 0; gj < 12; gj = gj + 1)
            in_i[gj] <= nivel(gj, cyc + 1);

    // ------------------------------------------------------- errores y casos
    integer errores = 0, err_caso = 0, ncasos = 0;
    reg [8*64-1:0] caso_act;
    reg [8*64-1:0] res_nom [0:31];
    integer        res_err [0:31];

    task caso_ini(input [8*64-1:0] n);
        begin
            caso_act = n; err_caso = 0;
            $display("\n==== CASO %0s (t = %0.3f ms)", n, $realtime / 1.0e6);
        end
    endtask
    task caso_fin;
        begin
            res_nom[ncasos] = caso_act; res_err[ncasos] = err_caso; ncasos = ncasos + 1;
        end
    endtask

    task falla(input [8*160-1:0] txt, input [8*192-1:0] esp, input [8*192-1:0] obt);
        begin
            errores = errores + 1; err_caso = err_caso + 1;
            $display("FALLA [%0s] t=%0.3f ms: %0s\n      esperado: \"%0s\"\n      obtenido: \"%0s\"",
                     caso_act, $realtime / 1.0e6, txt, esp, obt);
        end
    endtask

    task comprobar(input cond, input [8*160-1:0] txt);
        begin
            if (cond) $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, txt);
            else      falla(txt, "verdadero", "falso");
        end
    endtask

    // ------------------------------------------------------- receptor TX
    reg [8*192-1:0] lineas [0:1023];
    integer         l_cyc  [0:1023];
    reg [8*192-1:0] lbuf = 0;
    integer nl = 0, li = 0;
    reg [7:0] rb;
    integer rk;
    initial begin
        forever begin
            @(negedge tx_pc);
            #(TBIT / 2);
            if (tx_pc === 1'b0) begin
                for (rk = 0; rk < 8; rk = rk + 1) begin
                    #(TBIT);
                    rb[rk] = tx_pc;
                end
                #(TBIT);
                if (tx_pc !== 1'b1) begin
                    errores = errores + 1; err_caso = err_caso + 1;
                    $display("FALLA t=%0.3f ms: error de trama en TX", $realtime / 1.0e6);
                end
                if (rb == 8'h0A) begin
                    lineas[nl] = lbuf; l_cyc[nl] = cyc; nl = nl + 1; lbuf = 0;
                end else if (rb != 8'h0D) begin
                    lbuf = {lbuf[8*191-1:0], rb};
                end
            end
        end
    end

    // la salida al ESP32 es una copia de la de la PC
    integer n_dif_esp = 0;
    always @(tx_pc or tx_esp)
        if (tx_pc !== tx_esp) n_dif_esp = n_dif_esp + 1;

    // ------------------------------------------------------- LCD: PCF8574 (0x27) + HD44780
    // Esclavo I2C de escritura con ACK en 0x27 (lcd_ack_en = 0: no responde).
    // P0=RS P1=RW P2=EN P3=luz P4..P7=D4..D7. En el flanco de bajada de EN el
    // HD44780 toma el medio byte (8 bits hasta el "function set" de 4 bits).
    // DDRAM: linea 1 en 0x00..0x0F, linea 2 en 0x40..0x4F.
    pullup(lcd_sda);
    pullup(lcd_scl);
    reg     lcd_ack_en = 1'b1;
    reg     lcd_ack    = 1'b0;
    assign  lcd_sda = lcd_ack ? 1'b0 : 1'bz;
    integer i2_nb = 0, i2_nack = 0;
    real    i2_nack_t = -1.0;            // ns del primer NACK de direccion
    reg [7:0] i2_b = 8'd0;
    reg     i2_es_dir = 1'b0, i2_ok = 1'b0;
    reg [7:0] pcf = 8'h00, pcf_ant = 8'h00;
    event   pcf_ev, lcd_ref_ev;
    always @(negedge lcd_sda) if (lcd_scl === 1'b1) begin
        i2_nb = 0; i2_b = 8'd0; i2_es_dir = 1'b1; i2_ok = 1'b0;     // START
    end
    always @(posedge lcd_scl)
        if (i2_nb < 8) begin i2_b = {i2_b[6:0], (lcd_sda === 1'b0) ? 1'b0 : 1'b1}; i2_nb = i2_nb + 1; end
    always @(negedge lcd_scl) begin
        if (i2_nb == 8) begin
            if (i2_es_dir) begin
                i2_ok = (i2_b == {7'h27, 1'b0}) && lcd_ack_en;
                if (!i2_ok) begin
                    i2_nack = i2_nack + 1;
                    if (i2_nack_t < 0.0) i2_nack_t = $realtime;
                end
            end else if (i2_ok) begin
                pcf_ant = pcf; pcf = i2_b; -> pcf_ev;
            end
            if (i2_ok) lcd_ack <= 1'b1;
            i2_nb = 9;
        end else if (i2_nb == 9) begin
            lcd_ack <= 1'b0; i2_nb = 0; i2_b = 8'd0; i2_es_dir = 1'b0;
        end
    end

    reg [7:0] ddram [0:127];
    reg       hd_4b = 1'b0, hd_medio = 1'b0;
    reg [3:0] hd_hi = 4'd0;
    reg [6:0] hd_ac = 7'd0;
    integer   hd_clr = 0, hd_n80 = 0, hd_err = 0, hd_nchr = 0;
    real      hd_t_clr = -1.0e12, hd_t80 = -1.0, hd_t80_ant = -1.0;
    integer   hj;
    initial for (hj = 0; hj < 128; hj = hj + 1) ddram[hj] = "?";
    task hd_instr(input [7:0] v, input rs);
        begin
            if ($realtime - hd_t_clr < 1.52e6) begin
                hd_err = hd_err + 1;
                $display("FALLA t=%0.3f ms: HD44780 recibe una orden antes de 1,52 ms tras borrar", $realtime / 1.0e6);
            end
            if (rs) begin
                if (hd_ac == 7'h4F) -> lcd_ref_ev;
                ddram[hd_ac] = v; hd_ac = hd_ac + 7'd1; hd_nchr = hd_nchr + 1;
            end else if (v[7]) begin
                hd_ac = v[6:0];
                if (v == 8'h80) begin hd_n80 = hd_n80 + 1; hd_t80_ant = hd_t80; hd_t80 = $realtime; end
            end else if (v[5]) begin
                hd_4b = ~v[4]; hd_medio = 1'b0;                 // function set
            end else if (v == 8'h01) begin
                for (hj = 0; hj < 128; hj = hj + 1) ddram[hj] = " ";
                hd_ac = 7'd0; hd_clr = hd_clr + 1; hd_t_clr = $realtime;
            end
        end
    endtask
    always @(pcf_ev) if (pcf_ant[2] && !pcf[2]) begin
        if (pcf[1]) begin
            hd_err = hd_err + 1;
            $display("FALLA t=%0.3f ms: escritura con RW = 1 en el LCD", $realtime / 1.0e6);
        end
        if (!hd_4b)         hd_instr({pcf[7:4], 4'h0}, pcf[0]);
        else if (!hd_medio) begin hd_hi = pcf[7:4]; hd_medio = 1'b1; end
        else begin hd_medio = 1'b0; hd_instr({hd_hi, pcf[7:4]}, pcf[0]); end
    end
    function [8*16-1:0] lcd_lin(input integer base);
        integer j;
        reg [8*16-1:0] r;
        begin
            r = 0;
            for (j = 0; j < 16; j = j + 1) r = {r[8*15-1:0], ddram[base + j]};
            lcd_lin = r;
        end
    endfunction

    // sondas internas (solo estadistica del arbitraje del caso m)
    // lcd_ref_cyc: flanco anterior a aquel en que el LCD toma el pedido de refresco
    // (su snap sale 3 flancos despues si no espera a ocupado ni cambia de canal)
    integer lcd_ref_cyc = -1, n_lcd_desc = 0;
    always @(posedge clk) begin
        if (dut.g_lcd.u_lcd.st == 4'd7 && dut.g_lcd.u_lcd.ref_pend === 1'b1) lcd_ref_cyc = cyc;
        if (dut.g_lcd.u_lcd.st == 4'd10 && dut.ocupado === 1'b1) n_lcd_desc = n_lcd_desc + 1;
    end

    // ------------------------------------------------------- envio RX
    reg     por_esp = 1'b0;
    integer cr_stop = 0;              // ciclo en que empieza el bit de parada del CR
    task linea_rx(input v);
        begin
            if (por_esp) rx_esp = v; else rx_pc = v;
        end
    endtask
    task enviar_byte(input [7:0] c, input marca);
        integer j;
        begin
            linea_rx(1'b0); #(TBIT);
            for (j = 0; j < 8; j = j + 1) begin linea_rx(c[j]); #(TBIT); end
            linea_rx(1'b1); if (marca) cr_stop = cyc; #(TBIT);
        end
    endtask
    task enviar(input [8*80-1:0] s);
        integer j;
        reg empezo;
        begin
            empezo = 0;
            for (j = 79; j >= 0; j = j - 1)
                if (empezo || s[j*8 +: 8] != 8'h00) begin
                    empezo = 1;
                    enviar_byte(s[j*8 +: 8], 1'b0);
                end
            enviar_byte(8'h0D, 1'b1);
            enviar_byte(8'h0A, 1'b0);
        end
    endtask

    // ------------------------------------------------------- lectura de lineas
    reg [8*192-1:0] lin;
    integer lin_cyc;
    reg     tomo;
    task tomar(input integer to_ms);
        integer t;
        begin
            t = 0;
            while (nl <= li && t < to_ms * 10) begin #(TCLK * CPMS / 10); t = t + 1; end
            if (nl <= li) begin
                tomo = 1'b0; lin = 0;
            end else begin
                tomo = 1'b1; lin = lineas[li]; lin_cyc = l_cyc[li]; li = li + 1;
            end
        end
    endtask

    task esperar(input [8*192-1:0] esp);
        begin
            tomar(400);
            if (!tomo)            falla("no llego la linea", esp, "(nada)");
            else if (lin !== esp) falla("linea distinta", esp, lin);
            else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        end
    endtask

    task silencio(input integer ms);
        begin
            #(TCLK * CPMS * ms);
            while (nl > li) begin
                falla("linea inesperada", "(ninguna)", lineas[li]);
                li = li + 1;
            end
        end
    endtask

    task esperar_ms(input integer ms);
        begin
            #(TCLK * CPMS * ms);
        end
    endtask

    // ------------------------------------------------------- analisis de texto
    function integer largo(input [8*192-1:0] s);
        integer i;
        begin
            largo = 0;
            for (i = 191; i >= 0; i = i - 1)
                if (largo == 0 && s[8*i +: 8] != 8'h00) largo = i + 1;
        end
    endfunction

    // numero que sigue a la clave (al inicio o tras un espacio); se salta el '.'
    // devuelve todo unos si no esta
    function [63:0] campo(input [8*192-1:0] s, input [8*192-1:0] k);
        integer L, KL, p, j, q, ok, enc, fin;
        reg [63:0] v;
        reg [7:0] c;
        begin
            L = largo(s); KL = largo(k);
            campo = {64{1'b1}};
            enc = 0;
            for (p = 0; p <= L - KL; p = p + 1)
                if (!enc) begin
                    ok = (p == 0) || (s[8*(L-p) +: 8] == 8'h20);
                    for (j = 0; j < KL; j = j + 1)
                        if (s[8*(L-1-p-j) +: 8] != k[8*(KL-1-j) +: 8]) ok = 0;
                    if (ok) begin
                        enc = 1; v = 0; fin = 0;
                        for (q = p + KL; q < L; q = q + 1)
                            if (!fin) begin
                                c = s[8*(L-1-q) +: 8];
                                if (c >= "0" && c <= "9") v = v * 10 + (c - "0");
                                else if (c != ".") fin = 1;
                            end
                        campo = v;
                    end
                end
        end
    endfunction

    function prefijo(input [8*192-1:0] s, input [8*192-1:0] p);
        integer L, PL, j;
        begin
            L = largo(s); PL = largo(p);
            prefijo = (L >= PL);
            for (j = 0; j < PL; j = j + 1)
                if (L >= PL && s[8*(L-1-j) +: 8] != p[8*(PL-1-j) +: 8]) prefijo = 1'b0;
        end
    endfunction

    // T en segundos con 9 decimales a partir de los ciclos (1 ciclo = 1000 ns)
    function [8*24-1:0] tstr(input [63:0] t);
        reg [63:0] ns;
        reg [8*24-1:0] r;
        begin
            ns = t * (64'd1_000_000_000 / CLK_HZ);
            $sformat(r, "%0d.%09d", ns / 64'd1_000_000_000, ns % 64'd1_000_000_000);
            tstr = r;
        end
    endfunction

    function [8*16-1:0] lista(input [3:0] m);
        integer i;
        reg [8*16-1:0] r;
        begin
            r = 0;
            for (i = 0; i < 4; i = i + 1)
                if (m[i]) begin
                    if (r != 0) r = {r[8*15-1:0], ","};
                    r = {r[8*15-1:0], 8'd49 + i[7:0]};
                end
            lista = r;
        end
    endfunction

    function [8*8-1:0] bits8(input [7:0] v);
        integer i;
        reg [8*8-1:0] r;
        begin
            for (i = 0; i < 8; i = i + 1) r[8*i +: 8] = v[i] ? "1" : "0";
            bits8 = r;
        end
    endfunction

    // ------------------------------------------------------- espejo de la configuracion
    integer src_tb  [1:4];
    integer edge_tb [1:4];      // 1 R, 2 F, 3 B, 0 O
    reg [3:0] mask_tb = 4'hF;
    reg [7:0] alm_tb  = 8'h00;
    task config_def;
        begin
            src_tb[1] = 1; src_tb[2] = 3; src_tb[3] = 6; src_tb[4] = 10;
            edge_tb[1] = 1; edge_tb[2] = 1; edge_tb[3] = 1; edge_tb[4] = 1;
            mask_tb = 4'hF;
        end
    endtask

    // ------------------------------------------------------- LED
    wire [4:0] leds = {led_contando_n, led_error_n, led_sin_contar_n, led_manual_n, led_auto_n};
    reg  [4:0] led_ant = 5'b11111;
    integer tr  [0:5*256-1];
    integer ntr [0:4];
    integer g_led = -1;           // flanco en que se encendio CONTANDO
    integer q;
    initial for (q = 0; q < 5; q = q + 1) ntr[q] = 0;
    always @(negedge clk) begin
        for (q = 0; q < 5; q = q + 1)
            if (leds[q] !== led_ant[q] && ntr[q] < 256) begin
                tr[q*256 + ntr[q]] = cyc; ntr[q] = ntr[q] + 1;
            end
        if (led_ant[4] === 1'b1 && leds[4] === 1'b0) g_led = cyc;
        led_ant = leds;
    end
    localparam integer L_CONT = 4, L_ERR = 3, L_SIN = 2, L_MAN = 1, L_AUTO = 0;

    // esp: nivel esperado {CONT, ERR, SIN, MAN, AUTO} (0 = encendido); cuidar: bits a revisar
    task chk_leds(input [4:0] esp, input [4:0] cuidar, input [8*64-1:0] txt);
        reg [8*192-1:0] e, o;
        begin
            @(negedge clk);
            if (((leds ^ esp) & cuidar) != 5'd0) begin
                $sformat(e, "CONT ERR SIN MAN AUTO = %b (mascara %b)", esp, cuidar);
                $sformat(o, "CONT ERR SIN MAN AUTO = %b", leds);
                falla(txt, e, o);
            end else
                $display("ok   [%0.3f ms] LED %0s: %b", $realtime / 1.0e6, txt, leds);
        end
    endtask

    // parpadeo: transiciones del LED k entre desde y hasta (ciclos) separadas
    // medio_ms +- 1 ms; al menos min_int intervalos
    task chk_parpadeo(input integer k, input integer medio_ms, input integer desde,
                      input integer hasta, input integer min_int, input [8*64-1:0] txt);
        integer j, ant, n, malos, d;
        reg [8*192-1:0] e, o;
        begin
            ant = -1; n = 0; malos = 0;
            for (j = 0; j < ntr[k]; j = j + 1)
                if (tr[k*256 + j] > desde && tr[k*256 + j] < hasta) begin
                    if (ant >= 0) begin
                        d = tr[k*256 + j] - ant;
                        n = n + 1;
                        if (d < (medio_ms - 1) * CPMS || d > (medio_ms + 1) * CPMS) begin
                            malos = malos + 1;
                            $display("      intervalo %0d ciclos", d);
                        end
                    end
                    ant = tr[k*256 + j];
                end
            if (n < min_int || malos != 0) begin
                $sformat(e, ">= %0d intervalos de %0d ms", min_int, medio_ms);
                $sformat(o, "%0d intervalos, %0d fuera de tolerancia", n, malos);
                falla(txt, e, o);
            end else
                $display("ok   [%0.3f ms] %0s: %0d intervalos de %0d ms", $realtime / 1.0e6, txt, n, medio_ms);
        end
    endtask

    // ------------------------------------------------------- comprobacion de conteos
    integer ult_T;
    integer d_snap0 = -1;
    integer cobt [1:4];
    // lin = linea con "pref T=<s> C1=.. C4=..". G = apertura; T_esp < 0: libre
    task verif_conteo(input [8*8-1:0] pref, input integer G, input [3:0] mask,
                      input integer T_esp, input chk_snap, input [8*64-1:0] txt);
        reg [63:0] v;
        integer T, n, a, a_ok, a_pri, coh, d;
        integer cexp [1:4];
        reg [8*192-1:0] esp, e2, o2;
        begin
            v = campo(lin, "T=");
            T = v / (1_000_000_000 / CLK_HZ);
            ult_T = T;
            if (v == {64{1'b1}} || (v % (1_000_000_000 / CLK_HZ)) != 0) begin
                falla({txt, ": falta T o no es un numero entero de ciclos"}, "T=<s>", lin);
                T = 0;
            end
            if (T_esp >= 0 && T != T_esp) begin
                $sformat(e2, "T = %0d ciclos", T_esp); $sformat(o2, "T = %0d ciclos", T);
                falla({txt, ": T exacto"}, e2, o2);
            end
            for (n = 1; n <= 4; n = n + 1) begin
                v = campo(lin, {"C", 8'd48 + n[7:0], "="});
                cobt[n] = v;
                cexp[n] = mask[n-1] ? flancos(src_tb[n], G - 2, G + T - 3, edge_tb[n]) : 0;
            end
            $sformat(esp, "%0s T=%0s C1=%0d C2=%0d C3=%0d C4=%0d", pref, tstr(T),
                     cexp[1], cexp[2], cexp[3], cexp[4]);
            if (lin !== esp) falla({txt, ": Cn = flancos en [G-2, G+T-3]"}, esp, lin);
            else $display("ok   [%0.3f ms] %0s (G=%0d T=%0d)", $realtime / 1.0e6, lin, G, T);
            // coherencia pura: ventanas A..A+T-1 que explican todos los canales
            a_ok = 0; a_pri = 0; coh = 0;
            for (n = 1; n <= 4; n = n + 1) if (mask[n-1] && tipo[src_tb[n]] == 1) coh = 1;
            if (coh && T > 0) begin
                for (a = G - 40; a <= G + 40; a = a + 1) begin
                    coh = 1;
                    for (n = 1; n <= 4; n = n + 1)
                        if (mask[n-1] && tipo[src_tb[n]] == 1 &&
                            flancos(src_tb[n], a, a + T - 1, edge_tb[n]) != cobt[n]) coh = 0;
                    if (coh) begin
                        if (a_ok == 0) a_pri = a;
                        a_ok = a_ok + 1;
                    end
                end
                if (a_ok == 0)
                    falla({txt, ": coherencia (una sola ventana para todos los canales)"},
                          "existe A", "ninguna ventana A en G-40..G+40 explica todos los Cn");
                else
                    $display("       coherente: %0d ventanas A posibles en G-40..G+40 (la de la formula es A = G-2)", a_ok);
            end
            // instante de la captura: uart_rx decide el bit de parada a 9/16 del bit
            // (~11 ciclos + 2 del sincronizador) y el snap sale con latencia fija
            // (5 ciclos despues de que uart_rx decide el bit de parada). Con 20
            // ciclos por bit cae justo despues del bit de parada. Se exige:
            // latencia entre 1/2 bit y 1 bit + 8 ciclos, e igual
            // en todas las capturas (+-1 ciclo por el NCO de 16x).
            if (chk_snap) begin
                d = (G + T + 1) - cr_stop;      // flanco de snap - inicio del bit de parada
                $display("       snap %0d ciclos despues del inicio del bit de parada del CR", d);
                if (d_snap0 < 0) d_snap0 = d;
                if (d < BAUD_CIC / 2 || d > BAUD_CIC + 8 || d > d_snap0 + 1 || d < d_snap0 - 1) begin
                    $sformat(e2, "latencia fija de la captura: %0d..%0d ciclos y = %0d +-1", BAUD_CIC / 2, BAUD_CIC + 8, d_snap0);
                    $sformat(o2, "%0d ciclos", d);
                    falla({txt, ": instante de la captura"}, e2, o2);
                end
            end
        end
    endtask

    // ERR esperado (y !ALM si el bit 3 es nuevo)
    task err_esp(input [8*80-1:0] cmd, input integer n);
        reg [8*192-1:0] e;
        begin
            enviar(cmd);
            $sformat(e, "ERR %0d", n);
            esperar(e);
            if (!alm_tb[3]) begin
                alm_tb = alm_tb | 8'h08;
                $sformat(e, "!ALM %0s", bits8(alm_tb));
                esperar(e);
            end
        end
    endtask

    task orden_ok(input [8*80-1:0] cmd);
        begin
            enviar(cmd);
            esperar("OK");
        end
    endtask

    task boton_ini; begin b_ini = 1'b0; esperar_ms(DEB_MS + 3); b_ini = 1'b1; esperar_ms(DEB_MS + 2); end endtask
    task boton_fin; begin b_fin = 1'b0; esperar_ms(DEB_MS + 3); b_fin = 1'b1; esperar_ms(DEB_MS + 2); end endtask

    // ------------------------------------------------------- LCD: comprobacion
    task esperar_ref(input integer n);      // n refrescos completos (32 caracteres)
        integer j;
        begin
            for (j = 0; j < n; j = j + 1) @(lcd_ref_ev);
        end
    endtask
    task chk_lcd(input [8*16-1:0] e1, input [8*16-1:0] e2, input [8*64-1:0] txt);
        reg [8*16-1:0] o1, o2;
        reg [8*192-1:0] e, o;
        begin
            o1 = lcd_lin(0); o2 = lcd_lin(64);
            if (o1 !== e1 || o2 !== e2) begin
                $sformat(e, "\"%0s\" / \"%0s\"", e1, e2);
                $sformat(o, "\"%0s\" / \"%0s\"", o1, o2);
                falla(txt, e, o);
            end else
                $display("ok   [%0.3f ms] LCD \"%0s\" / \"%0s\": %0s", $realtime / 1.0e6, o1, o2, txt);
        end
    endtask

    // ------------------------------------------------------- secuencia
    integer G, T1, T2, cr0, i, n, k, qq;
    reg [63:0] f, nn, mm, rest, fteo;
    reg [8*192-1:0] e, guarda, o2;
    real fr, ft, tol;
    integer ch_v, o_al, s_l, t0, d_s;
    reg [8*16-1:0] o1, o16, e16;
    real dt;

    initial begin
        config_def;

        // ================================================================ arranque
        caso_ini("0 encendido: prueba de lamparas");
        #(TCLK * CPMS * 2);
        chk_leds(5'b00000, 5'b11111, "los 5 encendidos durante LAMP_MS");
        esperar_ms(LAMP_MS + 3);
        chk_leds(5'b11010, 5'b11111, "IDLE automatico: SIN CONTAR y AUTOMATICO");
        silencio(1);
        caso_fin;

        // ================================================================ a
        caso_ini("a *IDN? STAT? HELP?");
        enviar("*IDN?");
        cr0 = cr_stop;
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        chk_leds(5'b00001, 5'b00001, "AUTOMATICO apagado tras recibir una linea");
        while (cyc < cr0 + 56 * CPMS) @(negedge clk);
        chk_leds(5'b00000, 5'b00001, "AUTOMATICO encendido 50 ms despues");
        enviar("STAT?");
        esperar("STAT EST=IDLE MODO=AUTO CH=1,2,3,4 T=0.000000000 REST=0 ALM=00000000");
        enviar("HELP?");
        esperar("*IDN? *RST HELP? STAT? START STOP CLR GATE GATE:DEL GATE:WARN GATE:MAN COUNT? FINAL? FREQ? FREQ:GATE CH:EDGE CH:SRC CH:FILT CH? ALM? ALM:CLR");
        enviar("*idn?");
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        por_esp = 1'b1;
        enviar("*IDN?");
        por_esp = 1'b0;
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        $display("       (la ultima por la RX del ESP32)");
        orden_ok("FREQ:GATE 5");
        caso_fin;

        // ================================================================ b
        caso_ini("b START y COUNT? coherente");
        g_led = -1;
        orden_ok("START");
        G = g_led;
        comprobar(G > cr_stop && G < cr_stop + 60, "la compuerta abre tras el fin de linea de START");
        chk_leds(5'b01110, 5'b10110, "CONT: CONTANDO encendido, SIN CONTAR apagado");
        esperar_ms(3);
        enviar("COUNT?");
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? 1");
        T1 = ult_T;
        enviar("COUNT?");
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? 2");
        T2 = ult_T;
        comprobar(T2 > T1, "T crece entre dos COUNT? seguidos");
        // dos lineas sin esperar la respuesta
        enviar("COUNT?");
        enviar("COUNT?");
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b0, "COUNT? encadenado 1");
        T1 = ult_T;
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b0, "COUNT? encadenado 2");
        comprobar(ult_T > T1, "T crece en COUNT? encadenados");
        enviar("COUNT? 2");
        tomar(400);
        T1 = campo(lin, "T=") / (1_000_000_000 / CLK_HZ);
        $sformat(e, "CNT T=%0s C2=%0d", tstr(T1), flancos(src_tb[2], G - 2, G + T1 - 3, 1));
        if (lin !== e) falla("COUNT? 2", e, lin); else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        orden_ok("STOP");
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, -1, 1'b0, "!FIN tras STOP");
        T1 = ult_T;
        guarda = lin;
        enviar("FINAL?");
        tomar(400);
        verif_conteo("FIN", G, 4'hF, T1, 1'b0, "FINAL? igual a !FIN");
        chk_leds(5'b10000, 5'b10000, "FIN: CONTANDO apagado");
        caso_fin;

        // ================================================================ c
        caso_ini("c GATE exacto, !FIN, FINAL?, !WARN");
        g_led = -1;
        orden_ok("GATE 10 1,2");
        mask_tb = 4'h3;
        G = g_led;
        esperar("!FIN T=0.010000000 C1=1250 C2=1000 C3=0 C4=0");
        lin = lineas[li-1];
        verif_conteo("!FIN", G, 4'h3, 10 * CPMS, 1'b0, "GATE 10 1,2 contra la formula");
        enviar("FINAL?");
        esperar("FIN T=0.010000000 C1=1250 C2=1000 C3=0 C4=0");
        enviar("FINAL? 2");
        esperar("FIN T=0.010000000 C2=1000");
        // compuerta de 7 ms: P = 13 no divide a T
        g_led = -1;
        orden_ok("GATE 7 1,2,3,4");
        mask_tb = 4'hF;
        G = g_led;
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, 7 * CPMS, 1'b0, "GATE 7 (C1=875 C2=700 C4=1000 exactos)");
        comprobar(cobt[1] == 875 && cobt[2] == 700 && cobt[4] == 1000, "conteo = f*t para P que divide a T");
        // aviso
        orden_ok("GATE:WARN 4");
        g_led = -1;
        orden_ok("GATE 10 1,2");
        mask_tb = 4'h3;
        G = g_led;
        esperar("!WARN REST=4");
        k = lin_cyc;
        $display("       !WARN termino de llegar %0d ciclos despues de abrir", k - G);
        comprobar(k >= G + 6 * CPMS && k < G + 10 * CPMS, "!WARN cuando faltan 4 ms (antes de !FIN)");
        esperar("!FIN T=0.010000000 C1=1250 C2=1000 C3=0 C4=0");
        comprobar(lin_cyc > k, "!WARN llega antes que !FIN");
        orden_ok("GATE:WARN 0");
        caso_fin;

        // ================================================================ d
        caso_ini("d GATE:DEL: ARM y luego CONT");
        orden_ok("GATE:DEL 300");
        for (qq = 0; qq < 5; qq = qq + 1) ntr[qq] = 0;
        enviar("GATE 20 1,2");
        cr0 = cr_stop;
        esperar("OK");
        enviar("STAT?");
        tomar(400);
        rest = campo(lin, "REST=");
        $sformat(e, "STAT EST=ARM MODO=AUTO CH=1,2 T=0.000000000 REST=%0d ALM=00000000", rest);
        if (lin !== e || rest > 300 || rest < 280) falla("STAT? en ARM (REST 280..300)", e, lin);
        else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        while (cyc < cr0 + 290 * CPMS) @(negedge clk);
        chk_parpadeo(L_CONT, 125, cr0 + 5 * CPMS, cr0 + 290 * CPMS, 1, "CONTANDO a 4 Hz en ARM");
        chk_leds(5'b00100, 5'b00100, "ARM: SIN CONTAR apagado");
        while (cyc < cr0 + 308 * CPMS) @(negedge clk);
        enviar("STAT?");
        tomar(400);
        rest = campo(lin, "REST=");
        T1 = campo(lin, "T=") / (1_000_000_000 / CLK_HZ);
        $sformat(e, "STAT EST=CONT MODO=AUTO CH=1,2 T=%0s REST=%0d ALM=00000000", tstr(T1), rest);
        if (lin !== e || rest > 20 || rest < 1 || T1 < 1) falla("STAT? en CONT tras el retardo", e, lin);
        else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        esperar("!FIN T=0.020000000 C1=2500 C2=2000 C3=0 C4=0");
        k = lin_cyc - cr0;
        $display("       !FIN llego %0d ciclos despues del CR de GATE", k);
        comprobar(k > 320 * CPMS && k < 340 * CPMS, "retardo de 300 ms + compuerta de 20 ms");
        orden_ok("GATE:DEL 0");
        caso_fin;

        // ================================================================ f
        caso_ini("f errores ERR 1..5 y rangos (sec. 11.3)");
        for (qq = 0; qq < 5; qq = qq + 1) ntr[qq] = 0;
        err_esp("FOO", 1);
        k = cyc;
        chk_leds(5'b00000, 5'b01000, "ERROR encendido tras ERR");
        err_esp("STAT", 1);
        err_esp("*IDN", 1);
        err_esp("COUNT? 5", 2);
        err_esp("COUNT? 0", 2);
        err_esp("FINAL? 5", 2);
        err_esp("FREQ? 5", 2);
        err_esp("CH? 0", 2);
        err_esp("CH? 5", 2);
        err_esp("GATE 0", 2);
        err_esp("GATE 2592000001", 2);
        err_esp("GATE 4294967296", 2);
        err_esp("GATE abc", 2);
        err_esp("GATE 10 1,,2", 2);
        err_esp("GATE:DEL 2592000001", 2);
        err_esp("FREQ:GATE 0", 2);
        err_esp("FREQ:GATE 40001", 2);
        err_esp("START 0", 2);
        err_esp("START 1,5", 2);
        err_esp("START 9", 2);
        err_esp("CH:SRC 1 12", 2);
        err_esp("CH:SRC 5 0", 2);
        err_esp("CH:FILT 1 256", 2);
        err_esp("CH:EDGE 1 X", 2);
        err_esp("CH:EDGE 5 R", 2);
        orden_ok("FREQ:GATE 40000");
        orden_ok("FREQ:GATE 1");
        orden_ok("FREQ:GATE 5");
        orden_ok("GATE:DEL 2592000000");
        orden_ok("GATE:DEL 0");
        // ERR 5: 64 caracteres; 63 caracteres se aceptan
        e = 0; for (n = 0; n < 64; n = n + 1) e = {e[8*191-1:0], "X"};
        err_esp(e[8*80-1:0], 5);
        e = "*IDN?"; for (n = 5; n < 64; n = n + 1) e = {e[8*191-1:0], " "};
        err_esp(e[8*80-1:0], 5);
        e = "*IDN?"; for (n = 5; n < 63; n = n + 1) e = {e[8*191-1:0], " "};
        enviar(e[8*80-1:0]);
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        $display("       (linea de 63 caracteres aceptada)");
        // ERR 4 durante CONT; orden 2 antes que 4
        orden_ok("GATE 2592000000 1");
        mask_tb = 4'h1;
        enviar("STAT?");
        tomar(400);
        rest = campo(lin, "REST=");
        T1 = campo(lin, "T=") / (1_000_000_000 / CLK_HZ);
        $sformat(e, "STAT EST=CONT MODO=AUTO CH=1 T=%0s REST=%0d ALM=00001000", tstr(T1), rest);
        if (lin !== e || rest < 64'd2591999990 || rest > 64'd2592000000) falla("STAT? con GATE de 30 dias", e, lin);
        else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        err_esp("START", 4);
        err_esp("GATE 5", 4);
        err_esp("GATE 0", 2);
        orden_ok("CLR");
        silencio(5);
        enviar("STAT?");
        esperar("STAT EST=IDLE MODO=AUTO CH=1 T=0.000000000 REST=0 ALM=00001000");
        enviar("FINAL?");
        esperar("FIN T=0.000000000 C1=0 C2=0 C3=0 C4=0");
        // ERR 4 en ARM; STOP en ARM -> FIN con conteo 0
        orden_ok("GATE:DEL 50");
        orden_ok("GATE 10");
        err_esp("GATE 10", 4);
        err_esp("START", 4);
        k = cyc;                          // llegada del ultimo ERR
        orden_ok("STOP");
        esperar("!FIN T=0.000000000 C1=0 C2=0 C3=0 C4=0");
        orden_ok("GATE:DEL 0");
        enviar("ALM?");
        esperar("ALM 00001000");
        orden_ok("ALM:CLR");
        alm_tb = 8'h00;
        enviar("ALM?");
        esperar("ALM 00000000");
        // sin alarmas solo queda el destello de 200 ms del ultimo ERR
        while (cyc < k + 150 * CPMS) @(negedge clk);
        chk_leds(5'b00000, 5'b01000, "ERROR encendido 150 ms despues del ultimo ERR (destello)");
        while (cyc < k + 215 * CPMS) @(negedge clk);
        chk_leds(5'b01000, 5'b01000, "ERROR apagado 215 ms despues del ultimo ERR y tras ALM:CLR");
        caso_fin;

        // ================================================================ e
        caso_ini("e FREQ? contra el valor teorico, NAN");
        // FREQ:GATE 5 se dio al final de (a). Desde la v1.1 (§11.6) el cambio
        // descarta la ventana en curso y abre una de 5 ms enseguida; la espera
        // hasta los 1015 ms es solo margen (el caso l prueba el descarte).
        while (cyc < 1015 * CPMS) @(negedge clk);
        enviar("FREQ?");
        for (n = 1; n <= 4; n = n + 1) begin
            tomar(400);
            k = per[src_tb[n]];
            f  = campo(lin, {"FRQ", 8'd48 + n[7:0], "="});
            nn = campo(lin, "N=");
            mm = campo(lin, "M=");
            fteo = (64'd1_000_000_000 + k / 2) / k;     // mHz
            $sformat(e, "FRQ%0d=%0d.%03d N=%0d M=%0d", n, fteo / 1000, fteo % 1000, nn, mm);
            if (lin !== e || mm != nn * k || nn < 5 * CPMS / k - 3)
                falla("FREQ? periodo entero (exacto, M = N*P, ventana completa)", e, lin);
            else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        end
        orden_ok("CH:SRC 3 2");
        orden_ok("CH:SRC 4 5");
        src_tb[3] = 2; src_tb[4] = 5;
        esperar_ms(12);
        enviar("FREQ? 3");
        tomar(400);
        f  = campo(lin, "FRQ3=");
        nn = campo(lin, "N=");
        mm = campo(lin, "M=");
        fr = f / 1000.0;
        ft = CLK_HZ * 10.0 / 73.0;
        tol = ft / mm + 0.001;           // resolucion 1/(f_clk*t_g)
        fteo = (nn * 64'd1_000_000_000 + mm / 2) / mm;
        $display("       f = %0.3f Hz, teorica %0.3f Hz, tolerancia %0.3f Hz", fr, ft, tol);
        $sformat(e, "FRQ3=%0d.%03d N=%0d M=%0d", fteo / 1000, fteo % 1000, nn, mm);
        if (lin !== e) falla("FREQ? 3 formato y N*f_clk/M redondeado", e, lin);
        $sformat(e, "|f - %0.3f| <= %0.3f", ft, tol);
        $sformat(o2, "f = %0.3f", fr);
        if (fr - ft > tol || ft - fr > tol || nn < 600) falla("FREQ? P = 7,3 ciclos dentro de la resolucion", e, o2);
        else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        enviar("FREQ? 4");
        esperar("FRQ4=NAN");
        enviar("FREQ?");
        for (n = 1; n <= 3; n = n + 1) begin
            tomar(400);
            comprobar(prefijo(lin, {"FRQ", 8'd48 + n[7:0], "="}) && campo(lin, "N=") > 300, "FREQ? sin argumento: canal con senal");
        end
        esperar("FRQ4=NAN");
        orden_ok("CH:SRC 3 6");
        orden_ok("CH:SRC 4 10");
        src_tb[3] = 6; src_tb[4] = 10;
        caso_fin;

        // ================================================================ g
        caso_ini("g modo manual con botones, RESET corto, LED");
        // mascara vigente = 1,2,3,4 (sin *RST para no cambiar FREQ:GATE)
        g_led = -1;
        orden_ok("GATE 1 1,2,3,4");
        mask_tb = 4'hF;
        G = g_led;
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, 1 * CPMS, 1'b0, "GATE 1 (1 ms)");
        sel = 1'b0;
        esperar("!MODO MAN");
        esperar_ms(1);
        chk_leds(5'b11001, 5'b10111, "IDLE manual: MANUAL encendido, AUTOMATICO apagado");
        enviar("STAT?");
        esperar("STAT EST=FIN MODO=MAN CH=1,2,3,4 T=0.001000000 REST=0 ALM=00000000");
        err_esp("START", 3);
        err_esp("GATE 10", 3);
        err_esp("STOP", 3);
        err_esp("CLR", 3);
        err_esp("START 9", 2);
        g_led = -1;
        boton_ini;
        G = g_led;
        comprobar(G > 0, "INICIO abre la compuerta");
        chk_leds(5'b01101, 5'b10111, "CONT manual: CONTANDO y MANUAL encendidos");
        esperar_ms(3);
        enviar("COUNT?");
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? en modo manual");
        enviar("STAT?");
        tomar(400);
        T1 = campo(lin, "T=") / (1_000_000_000 / CLK_HZ);
        $sformat(e, "STAT EST=CONT MODO=MAN CH=1,2,3,4 T=%0s REST=0 ALM=00001000", tstr(T1));
        if (lin !== e) falla("STAT? en CONT manual", e, lin); else $display("ok   [%0.3f ms] %0s", $realtime / 1.0e6, lin);
        for (qq = 0; qq < 5; qq = qq + 1) ntr[qq] = 0;
        boton_fin;
        k = cyc;
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, -1, 1'b0, "!FIN con el boton FINAL");
        T1 = ult_T;
        enviar("FINAL?");
        tomar(400);
        verif_conteo("FIN", G, 4'hF, T1, 1'b0, "FINAL? tras el boton FINAL");
        while (cyc < k + 1150 * CPMS) @(negedge clk);
        chk_parpadeo(L_SIN, 500, k, cyc, 1, "SIN CONTAR a 1 Hz en FIN");
        chk_leds(5'b10000, 5'b10000, "FIN: CONTANDO apagado");
        // RESET corto = CLR
        b_rst = 1'b0; esperar_ms(DEB_MS + 3); b_rst = 1'b1;
        silencio(10);
        enviar("STAT?");
        esperar("STAT EST=IDLE MODO=MAN CH=1,2,3,4 T=0.000000000 REST=0 ALM=00001000");
        enviar("FINAL?");
        esperar("FIN T=0.000000000 C1=0 C2=0 C3=0 C4=0");
        chk_leds(5'b11011, 5'b10100, "RESET corto: IDLE (SIN CONTAR encendido)");
        // GATE:MAN: compuerta por tiempo con el boton
        sel = 1'b1;
        esperar("!MODO AUTO");
        orden_ok("GATE:MAN 15");
        sel = 1'b0;
        esperar("!MODO MAN");
        g_led = -1;
        boton_ini;
        G = g_led;
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, 15 * CPMS, 1'b0, "GATE:MAN 15 con el boton INICIO");
        comprobar(cobt[1] == 1875 && cobt[2] == 1500, "conteo = f*t en GATE:MAN");
        sel = 1'b1;
        esperar("!MODO AUTO");
        esperar_ms(1);
        chk_leds(5'b10010, 5'b10010, "vuelta a automatico");
        orden_ok("GATE:MAN 0");
        orden_ok("ALM:CLR");
        alm_tb = 8'h00;
        caso_fin;

        // ================================================================ h
        caso_ini("h CH:SRC, CH:EDGE B/F/O, CH:FILT");
        orden_ok("CH:SRC 1 0");
        src_tb[1] = 0;
        enviar("CH? 1");
        esperar("CH1 SRC=0 EDGE=R FILT=0");
        orden_ok("GATE 10 1");
        esperar("!FIN T=0.010000000 C1=400 C2=0 C3=0 C4=0");
        orden_ok("CH:SRC 1 1");
        src_tb[1] = 1;
        orden_ok("CH:EDGE 2 B");
        enviar("CH? 2");
        esperar("CH2 SRC=3 EDGE=B FILT=0");
        orden_ok("GATE 10 2");
        esperar("!FIN T=0.010000000 C1=0 C2=2000 C3=0 C4=0");
        orden_ok("CH:EDGE 2 F");
        orden_ok("GATE 10 2");
        esperar("!FIN T=0.010000000 C1=0 C2=1000 C3=0 C4=0");
        orden_ok("CH:EDGE 2 O");
        enviar("CH? 2");
        esperar("CH2 SRC=3 EDGE=O FILT=0");
        orden_ok("GATE 10 2");
        esperar("!FIN T=0.010000000 C1=0 C2=0 C3=0 C4=0");
        orden_ok("CH:EDGE 2 R");
        // B con la formula y entrada que no divide (P = 7 en CH4, ambos flancos)
        orden_ok("CH:EDGE 4 B");
        edge_tb[4] = 3;
        g_led = -1;
        orden_ok("GATE 9 1,2,3,4");
        mask_tb = 4'hF;
        G = g_led;
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, 9 * CPMS, 1'b0, "CH4 con EDGE B (formula, ambos flancos)");
        orden_ok("CH:EDGE 4 R");
        edge_tb[4] = 1;
        // filtro: in4 tiene un glitch de 2 ciclos por periodo de 50
        orden_ok("CH:SRC 3 4");
        orden_ok("GATE 10 3");
        esperar("!FIN T=0.010000000 C1=0 C2=0 C3=400 C4=0");
        orden_ok("CH:FILT 3 3");
        enviar("CH? 3");
        esperar("CH3 SRC=4 EDGE=R FILT=3");
        orden_ok("GATE 10 3");
        esperar("!FIN T=0.010000000 C1=0 C2=0 C3=200 C4=0");
        orden_ok("CH:FILT 3 2");
        orden_ok("GATE 10 3");
        esperar("!FIN T=0.010000000 C1=0 C2=0 C3=400 C4=0");
        $display("       (FILT 2 deja pasar el glitch de 2 ciclos; FILT 3 lo elimina)");
        orden_ok("CH:FILT 3 0");
        orden_ok("CH:SRC 3 6");
        caso_fin;

        // ================================================================ i
        caso_ini("i perdida de senal: !ALM, LED ERROR 2 Hz, ALM:CLR");
        orden_ok("CH:SRC 4 5");
        src_tb[4] = 5;
        for (qq = 0; qq < 5; qq = qq + 1) ntr[qq] = 0;
        orden_ok("START 1,2,3,4");
        k = cyc;
        esperar("!ALM 00000010");
        alm_tb = 8'h02;
        $display("       !ALM llego %0d ms despues de START (ventana de 5 ms)", (lin_cyc - k) / CPMS);
        comprobar(lin_cyc - k < 20 * CPMS, "alarma dentro de 2 ventanas de frecuencia");
        enviar("ALM?");
        esperar("ALM 00000010");
        enviar("STAT?");
        tomar(400);
        comprobar(prefijo(lin, "STAT EST=CONT MODO=AUTO CH=1,2,3,4 T=") && campo(lin, "ALM=") == 10,
                  "STAT? muestra ALM=00000010");
        while (cyc < k + 800 * CPMS) @(negedge clk);
        chk_parpadeo(L_ERR, 250, k + 20 * CPMS, cyc, 2, "ERROR a 2 Hz con alarma activa");
        orden_ok("STOP");
        tomar(400);
        comprobar(prefijo(lin, "!FIN T="), "!FIN tras STOP");
        orden_ok("ALM:CLR");
        alm_tb = 8'h00;
        enviar("ALM?");
        esperar("ALM 00000000");
        for (qq = 0; qq < 5; qq = qq + 1) ntr[qq] = 0;
        esperar_ms(300);
        comprobar(ntr[L_ERR] == 0 && led_error_n === 1'b1, "ERROR apagado y quieto tras ALM:CLR");
        orden_ok("CH:SRC 4 10");
        src_tb[4] = 10;
        caso_fin;

        // ================================================================ j
        caso_ini("j desborde de contador (force interno)");
        orden_ok("START 1");
        mask_tb = 4'h1;
        esperar_ms(1);
        force dut.u_nucleo.g_ch[0].u_cnt.cnt = 40'hFF_FFFF_FFF0;
        #(TCLK * 2);
        release dut.u_nucleo.g_ch[0].u_cnt.cnt;
        esperar("!ALM 00000001");
        orden_ok("STOP");
        tomar(400);
        comprobar(prefijo(lin, "!FIN T="), "!FIN tras STOP");
        enviar("ALM?");
        esperar("ALM 00000001");
        orden_ok("ALM:CLR");
        caso_fin;

        // ================================================================ k
        caso_ini("k RESET largo: reset del sistema y prueba de lamparas");
        orden_ok("CH:EDGE 2 F");
        orden_ok("CH:SRC 3 9");
        orden_ok("GATE:WARN 3");
        orden_ok("*RST");
        enviar("CH? 2");
        esperar("CH2 SRC=3 EDGE=R FILT=0");
        enviar("CH? 3");
        esperar("CH3 SRC=6 EDGE=R FILT=0");
        orden_ok("GATE 2");
        tomar(400);
        comprobar(prefijo(lin, "!FIN T=0.002000000 C1=250 C2=200 C3=") && campo(lin, "C4=") != {64{1'b1}},
                  "*RST: sin !WARN, mascara 1..4, fuentes por defecto");
        orden_ok("CH:FILT 1 7");
        b_rst = 1'b0;
        esperar_ms(LARGO_MS + 5);
        chk_leds(5'b00000, 5'b11111, "durante el reset largo: los 5 encendidos");
        b_rst = 1'b1;
        esperar_ms(DEB_MS + 2);
        chk_leds(5'b00000, 5'b11111, "prueba de lamparas tras el reset");
        esperar_ms(LAMP_MS + 3);
        chk_leds(5'b11010, 5'b11111, "IDLE automatico tras el reset");
        silencio(2);
        enviar("CH? 1");
        esperar("CH1 SRC=1 EDGE=R FILT=0");
        enviar("STAT?");
        esperar("STAT EST=IDLE MODO=AUTO CH=1,2,3,4 T=0.000000000 REST=0 ALM=00000000");
        comprobar(n_dif_esp == 0, "TX al ESP32 identica a TX a la PC en toda la simulacion");
        caso_fin;

        // ================================================================ l
        caso_ini("l FREQ:GATE y CH:EDGE descartan la ventana en curso");
        // tras el reset la ventana es de 1000 ms: sin el descarte FREQ? daria NAN
        orden_ok("FREQ:GATE 4");
        k = cyc;
        while (cyc < k + 9 * CPMS) @(negedge clk);
        enviar("FREQ? 1");
        tomar(400);
        nn = campo(lin, "N=");
        mm = campo(lin, "M=");
        comprobar(prefijo(lin, "FRQ1=125000.000 N=") && mm == nn * 8 && mm <= 5 * CPMS && mm > 3 * CPMS - 16,
                  "FREQ:GATE 4 aplicado enseguida (M = N*8, ventana de 4 ms)");
        // ventana larga con datos validos; al cambiar a 15 ms los N/M viejos siguen
        orden_ok("FREQ:GATE 30");
        k = cyc;
        while (cyc < k + 70 * CPMS) @(negedge clk);
        orden_ok("FREQ:GATE 15");
        enviar("FREQ? 1");
        tomar(400);
        nn = campo(lin, "N=");
        mm = campo(lin, "M=");
        comprobar(prefijo(lin, "FRQ1=125000.000 N=") && mm == nn * 8 && mm > 28 * CPMS,
                  "FREQ? justo despues del cambio: N/M de la ventana de 30 ms siguen validos");
        esperar_ms(19);
        enviar("FREQ? 1");
        tomar(400);
        mm = campo(lin, "M=");
        comprobar(prefijo(lin, "FRQ1=125000.000 N=") && mm <= 16 * CPMS && mm > 14 * CPMS - 16,
                  "FREQ? tras la ventana nueva de 15 ms");
        // CH:EDGE B: la ventana nueva solo ve ambos flancos (P = 8, H = 4)
        orden_ok("FREQ:GATE 30");
        esperar_ms(10);
        orden_ok("CH:EDGE 1 B");
        k = cyc;
        while (cyc < k + 32 * CPMS) @(negedge clk);
        enviar("FREQ? 1");
        tomar(400);
        nn = campo(lin, "N=");
        mm = campo(lin, "M=");
        comprobar(prefijo(lin, "FRQ1=250000.000 N=") && mm == nn * 4 && mm > 28 * CPMS,
                  "CH:EDGE descarta la ventana mezclada (M = N*4)");
        orden_ok("CH:EDGE 1 R");
        caso_fin;

        // ================================================================ m
        caso_ini("m LCD 1602 por I2C: texto, canal, arbitraje del snap, NACK");
        comprobar(hd_4b && hd_clr >= 2 && hd_err == 0 && i2_nack == 0,
                  "LCD en 4 bits, iniciado al encender y tras el reset largo; sin NACK ni errores");
        orden_ok("CLR");
        esperar_ref(2);
        chk_lcd("AUT IDLE     0.0", "C1=            0", "IDLE tras CLR, mascara vacia: C1");
        dt = (hd_t80 - hd_t80_ant) / 1.0e6;
        $display("       intervalo entre refrescos: %0.3f ms", dt);
        comprobar(dt > 199.0 && dt < 201.0, "refresco cada 200 ms");
        // ---- GATE: CONT y luego FIN con el conteo final; el canal cambia cada 2 s
        orden_ok("GATE 1500 1,2");
        mask_tb = 4'h3;
        esperar_ms(600);
        esperar_ref(1);
        o1 = lcd_lin(0); o16 = lcd_lin(64);
        $display("       LCD en CONT: \"%0s\" / \"%0s\"", o1, o16);
        comprobar(prefijo(o1, "AUT CONT     0."), "linea 1 en CONT: AUT CONT y t < 1 s con 1 decimal");
        comprobar(prefijo(o16, "C1=") || prefijo(o16, "C2="), "linea 2: canal 1 o 2 (mascara 1,2)");
        esperar_ms(700);
        esperar("!FIN T=1.500000000 C1=187500 C2=150000 C3=0 C4=0");
        esperar_ref(2);
        ch_v = prefijo(lcd_lin(64), "C1=") ? 1 : 2;
        chk_lcd("AUT FIN      1.5", (ch_v == 1) ? "C1=       187500" : "C2=       150000",
                "FIN: tiempo y conteo final del canal mostrado");
        k = 0;
        while (k < 15 && prefijo(lcd_lin(64), (ch_v == 1) ? "C1=" : "C2=")) begin
            esperar_ref(1);
            k = k + 1;
        end
        esperar_ref(1);
        $display("       el canal cambio tras %0d refrescos", k);
        chk_lcd("AUT FIN      1.5", (ch_v == 1) ? "C2=       150000" : "C1=       187500",
                "el canal mostrado cambia (cada 2 s)");
        comprobar(k >= 1 && k <= 11, "cambio de canal en <= 2 s + 1 refresco");
        // ---- modo manual
        sel = 1'b0;
        esperar("!MODO MAN");
        esperar_ref(2);
        chk_lcd("MAN FIN      1.5", (ch_v == 1) ? "C2=       150000" : "C1=       187500", "modo manual: MAN");
        sel = 1'b1;
        esperar("!MODO AUTO");
        // ---- tiempos largos: 99999,x s con decimal; desde 100000 s en segundos enteros
        g_led = -1;
        orden_ok("START 1");
        mask_tb = 4'h1;
        G = g_led;
        esperar_ms(2);
        force dut.u_nucleo.u_temp.t = 48'd99_999_000_000;     // 99999,0 s a 1 MHz
        #(TCLK * 2);
        release dut.u_nucleo.u_temp.t;
        esperar_ref(2);
        o1 = lcd_lin(0); o16 = lcd_lin(64);
        $display("       LCD: \"%0s\" / \"%0s\"", o1, o16);
        comprobar(prefijo(o1, "AUT CONT 99999.") && o1[7:0] >= "0" && o1[7:0] <= "9",
                  "99999,x s: 5 digitos, punto y 1 decimal");
        comprobar(prefijo(o16, "C1=") && o16[7:0] >= "0" && o16[7:0] <= "9" && o16[8*13-1 -: 8] == " ",
                  "linea 2: C1 alineado a la derecha");
        force dut.u_nucleo.u_temp.t = 48'd100_000_000_000;    // 100000 s
        #(TCLK * 2);
        release dut.u_nucleo.u_temp.t;
        esperar_ref(2);
        chk_lcd("AUT CONT  100000", lcd_lin(64), "desde 100000 s: segundos enteros, 7 digitos");
        orden_ok("STOP");
        tomar(400);
        comprobar(prefijo(lin, "!FIN T=100000."), "!FIN con el tiempo forzado");
        orden_ok("CLR");
        // ---- arbitraje: COUNT? cuyo snap cae alrededor del snap del LCD
        g_led = -1;
        orden_ok("START 1,2,3,4");
        mask_tb = 4'hF;
        G = g_led;
        esperar_ms(3);
        enviar("COUNT?");
        tomar(400);
        verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? de referencia");
        d_s = G + ult_T + 1 - cr_stop;       // flanco del snap - inicio del bit de parada
        k = n_lcd_desc;
        for (o_al = -3; o_al <= 6; o_al = o_al + 1) begin
            // proximo snap del LCD (rejilla de 200 ms) con tiempo para mandar la linea
            s_l = lcd_ref_cyc + 4;
            while (s_l + o_al - d_s - 69 * BAUD_CIC < cyc + 10) s_l = s_l + 200 * CPMS;
            t0  = s_l + o_al - d_s - 69 * BAUD_CIC;       // 6 caracteres y 9 bits del CR
            while (cyc < t0) @(negedge clk);
            enviar("COUNT?");
            $display("       snap de la UART en el flanco %0d, del LCD previsto en %0d (%0d)",
                     cr_stop + d_s, s_l, cr_stop + d_s - s_l);
            tomar(400);
            verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? alineado con el snap del LCD");
        end
        $display("       lecturas del LCD descartadas por ocupado: %0d", n_lcd_desc - k);
        comprobar(n_lcd_desc - k >= 2, "el LCD descarta su lectura si la UART captura en medio");
        // rafaga de COUNT? seguidos mientras el LCD refresca
        k = hd_n80;
        for (qq = 0; qq < 20; qq = qq + 1) begin
            enviar("COUNT?");
            tomar(400);
            verif_conteo("CNT", G, 4'hF, -1, 1'b1, "COUNT? en rafaga con el LCD refrescando");
        end
        $display("       refrescos del LCD durante la rafaga: %0d", hd_n80 - k);
        comprobar(hd_n80 - k >= 1, "el LCD refresco durante la rafaga");
        orden_ok("STOP");
        tomar(400);
        verif_conteo("!FIN", G, 4'hF, -1, 1'b0, "!FIN tras la rafaga");
        T1 = ult_T;
        esperar_ref(2);
        o16 = lcd_lin(64);
        ch_v = o16[8*15 - 1 -: 8] - "0";
        $sformat(e16, "C%0d=%13d", ch_v, cobt[(ch_v >= 1 && ch_v <= 4) ? ch_v : 1]);
        $sformat(o1, "AUT FIN  %5d.%0d", T1 / CLK_HZ, (T1 / (CLK_HZ / 10)) % 10);
        chk_lcd(o1, e16, "FIN: el LCD muestra el tiempo y el conteo de !FIN");
        // ---- NACK: reintento de la inicializacion cada 1 s
        orden_ok("CLR");
        lcd_ack_en = 1'b0;
        k = i2_nack;
        esperar_ms(300);
        comprobar(i2_nack > k, "sin ACK el LCD recibe NACK");
        for (hj = 0; hj < 128; hj = hj + 1) ddram[hj] = "#";
        enviar("*IDN?");
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        lcd_ack_en = 1'b1;
        k = hd_clr;
        while (hd_clr == k && $realtime < i2_nack_t + 1.5e9) #(TCLK * 100);
        dt = (hd_t_clr - i2_nack_t) / 1.0e6;
        $display("       del primer NACK al borrado de la nueva inicializacion: %0.3f ms", dt);
        comprobar(hd_clr > k && dt >= 1000.0 && dt <= 1100.0, "reintento de la inicializacion 1 s despues del NACK");
        esperar_ref(2);
        o16 = lcd_lin(64);
        chk_lcd("AUT IDLE     0.0", {o16[8*16-1 -: 16], "=            0"}, "el LCD vuelve tras el NACK");
        comprobar(hd_err == 0, "sin errores de protocolo del HD44780 en toda la simulacion");
        caso_fin;

        silencio(5);
        $display("\n================ RESUMEN tb_sistema");
        for (i = 0; i < ncasos; i = i + 1)
            $display("%0s | %0s", res_err[i] == 0 ? "PASA " : "FALLA", res_nom[i]);
        if (errores == 0) $display("RESULTADO: PASA");
        else              $display("RESULTADO: FALLA (%0d errores)", errores);
        $finish;
    end

    initial begin
        #(TCLK * CPMS * 16000.0);
        $display("RESULTADO: FALLA (tiempo limite, caso %0s)", caso_act);
        $finish;
    end
endmodule
