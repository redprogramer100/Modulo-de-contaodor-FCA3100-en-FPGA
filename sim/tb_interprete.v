// tb_interprete: banco autoverificable de interprete_uart solo (sin el nucleo).
// Las entradas del nucleo son registros con valores fijos que el banco cambia a mano.
// El puerto de lectura del nucleo (rd_canal, rd_campo -> rd_dato) se modela con latencia
// de 2 ciclos (RD_LAT = 2, como en contador_top). NUM_CH = 4 (valor por defecto).
// UART a 1 Mbaud (BAUD reducido para que la simulacion sea corta), CLK_HZ = 100 MHz.
// Imprime "RESULTADO: PASA" o "RESULTADO: FALLA (n errores)".
`timescale 1ns/1ps
module tb_interprete;
    localparam integer CLK_HZ = 100_000_000;
    localparam integer BAUD   = 1_000_000;
    localparam real    TBIT   = 1.0e9 / BAUD;      // ns

    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg rst = 1'b1;
    reg rx  = 1'b1;
    wire tx;

    // entradas del nucleo
    reg  [1:0]   estado      = 2'd0;
    reg          modo_manual = 1'b0;
    reg  [7:0]   mask_activa = 8'h00;
    reg  [319:0] cnt_snap, cnt_fin;
    reg  [47:0]  t_snap, t_fin;
    reg  [31:0]  rest_ms_snap;
    reg  [255:0] frq_n, frq_m;
    reg  [7:0]   frq_ok;
    reg          evt_fin = 1'b0, evt_warn = 1'b0, evt_modo = 1'b0;
    reg  [7:0]   alm_nuc = 8'h00;

    wire cmd_start, cmd_gate, cmd_stop, cmd_clr, snap, alm_clr, actividad, err_cmd;
    wire [7:0]  cmd_mask, alm_uart;
    wire [31:0] gate_ms, gate_dly_ms, warn_ms, freq_gate_ms, man_gate_ms, cfg_src;
    wire [15:0] cfg_edge;
    wire [63:0] cfg_filt;
    wire [2:0]  rd_canal;
    wire [1:0]  rd_campo;
    reg  [39:0] rd_dato = 40'd0;

    // modelo del puerto de lectura con RD_LAT = 2 (como el nucleo en contador_top):
    // direccion registrada + rd_dato registrado
    reg [2:0] rd_canal_q; reg [1:0] rd_campo_q;
    always @(posedge clk) begin
        rd_canal_q <= rd_canal;
        rd_campo_q <= rd_campo;
        case (rd_campo_q)
            2'd0: rd_dato <= cnt_snap[rd_canal_q*40 +: 40];
            2'd1: rd_dato <= cnt_fin[rd_canal_q*40 +: 40];
            2'd2: rd_dato <= {8'd0, frq_n[rd_canal_q*32 +: 32]};
            default: rd_dato <= {8'd0, frq_m[rd_canal_q*32 +: 32]};
        endcase
    end

    // cambio de ventana a mitad de lectura: despues de la primera lectura de M del CH1
    // se cambian N y M del CH1 (el interprete debe releer y dar los valores nuevos)
    reg cambiar_ventana = 1'b0;
    integer n_reintento = -1;   // lecturas de M del CH1 despues del cambio
    always @(posedge clk)
        if (n_reintento >= 0 && dut.e_st == 4'd8 && dut.uk == 3'd6 && rd_canal == 3'd0)
            n_reintento = n_reintento + 1;     // E_LD de K_CHK
    always @(posedge clk)
        if (cambiar_ventana && dut.e_st == 4'd8 && dut.uk == 3'd4 && rd_canal == 3'd0) begin   // E_LD de K_RDM
            @(posedge clk);
            frq_n[31:0] = 32'd2000;
            frq_m[31:0] = 32'd50000000;
            cambiar_ventana = 1'b0;
            n_reintento = 0;
        end

    interprete_uart #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .RD_LAT(2)) dut (
        .clk(clk), .rst(rst), .rx_i(rx), .tx_o(tx),
        .cmd_start(cmd_start), .cmd_gate(cmd_gate), .cmd_stop(cmd_stop), .cmd_clr(cmd_clr),
        .cmd_mask(cmd_mask), .gate_ms(gate_ms), .gate_dly_ms(gate_dly_ms), .warn_ms(warn_ms),
        .freq_gate_ms(freq_gate_ms), .man_gate_ms(man_gate_ms),
        .cfg_src(cfg_src), .cfg_edge(cfg_edge), .cfg_filt(cfg_filt),
        .snap(snap), .alm_clr(alm_clr),
        .estado(estado), .modo_manual(modo_manual), .mask_activa(mask_activa),
        .rd_canal(rd_canal), .rd_campo(rd_campo), .rd_dato(rd_dato),
        .t_snap(t_snap), .t_fin(t_fin),
        .rest_ms_snap(rest_ms_snap), .frq_ok(frq_ok),
        .evt_fin(evt_fin), .evt_warn(evt_warn), .evt_modo(evt_modo),
        .alm_in(alm_nuc | alm_uart),
        .alm_uart(alm_uart), .actividad(actividad), .err_cmd(err_cmd));

    integer errores = 0;

    // ---------------- contadores de pulsos
    integer n_snap = 0, n_start = 0, n_gate = 0, n_stop = 0, n_clr = 0, n_aclr = 0, n_err = 0;
    realtime t_ult_snap = 0.0;
    always @(posedge clk) begin
        if (snap)      begin n_snap = n_snap + 1; t_ult_snap = $realtime; end
        if (cmd_start) n_start = n_start + 1;
        if (cmd_gate)  n_gate  = n_gate + 1;
        if (cmd_stop)  n_stop  = n_stop + 1;
        if (cmd_clr)   n_clr   = n_clr + 1;
        if (alm_clr)   n_aclr  = n_aclr + 1;
        if (err_cmd)   n_err   = n_err + 1;
    end

    // ---------------- receptor de la salida TX
    reg [8*192-1:0] lineas [0:63];
    reg [8*192-1:0] lbuf;
    integer nl = 0;
    reg [7:0] b;
    integer k;
    initial begin
        lbuf = 0;
        forever begin
            @(negedge tx);
            #(TBIT/2);
            if (tx !== 1'b0) begin
                $display("[%0t] TX: arranque falso", $time);
            end else begin
                for (k = 0; k < 8; k = k + 1) begin
                    #(TBIT);
                    b[k] = tx;
                end
                #(TBIT);
                if (tx !== 1'b1) begin
                    $display("[%0t] TX: error de trama", $time);
                    errores = errores + 1;
                end
                if (b == 8'h0A) begin
                    lineas[nl] = lbuf;
                    nl = nl + 1;
                    lbuf = 0;
                end else if (b != 8'h0D) begin
                    lbuf = {lbuf[8*191-1:0], b};
                end
            end
        end
    end

    // ---------------- envio por RX
    task enviar_byte(input [7:0] c);
        integer j;
        begin
            rx = 1'b0; #(TBIT);
            for (j = 0; j < 8; j = j + 1) begin rx = c[j]; #(TBIT); end
            rx = 1'b1; #(TBIT);
        end
    endtask

    realtime t_eol;
    // envia la cadena (sin ceros a la izquierda) y luego CR LF; t_eol = inicio del CR
    task enviar(input [8*80-1:0] s);
        integer j;
        reg empezo;
        begin
            empezo = 0;
            for (j = 79; j >= 0; j = j - 1)
                if (empezo || s[j*8 +: 8] != 8'h00) begin
                    empezo = 1;
                    enviar_byte(s[j*8 +: 8]);
                end
            t_eol = $realtime;
            enviar_byte(8'h0D);
            enviar_byte(8'h0A);
        end
    endtask

    // ---------------- comprobacion de lineas
    integer li = 0;
    task esperar(input [8*192-1:0] esp);
        integer t;
        begin
            t = 0;
            while (nl <= li && t < 3000) begin #1000; t = t + 1; end
            if (nl <= li) begin
                $display("FALLA: no llego la linea %0d; se esperaba \"%0s\"", li, esp);
                errores = errores + 1;
            end else begin
                if (lineas[li] !== esp) begin
                    $display("FALLA: linea %0d\n   llego  \"%0s\"\n   espera \"%0s\"", li, lineas[li], esp);
                    errores = errores + 1;
                end else
                    $display("ok   : %0s", lineas[li]);
                li = li + 1;
            end
        end
    endtask

    task comprobar(input cond, input [8*64-1:0] txt);
        begin
            if (!cond) begin
                $display("FALLA: %0s", txt);
                errores = errores + 1;
            end else
                $display("ok   : %0s", txt);
        end
    endtask

    task silencio(input integer us);   // no debe llegar ninguna linea en ese tiempo
        begin
            #(us * 1000);
            if (nl != li) begin
                $display("FALLA: linea inesperada \"%0s\"", lineas[li]);
                errores = errores + 1;
                li = nl;
            end
        end
    endtask

    integer s0, g0, st0, c0, a0;
    real dl;
    initial begin
        // valores fijos del nucleo
        cnt_snap = {40'd42, 40'd1000000, 40'd999, 40'd10, 40'hFF_FFFF_FFFF,
                    40'd1234567890, 40'd1, 40'd0};                    // CH8 .. CH1
        t_snap   = 48'd123456789;                                     // 1.234567890 s
        cnt_fin  = {280'd0, 40'd7};
        t_fin    = 48'd1;                                             // 10 ns
        rest_ms_snap = 32'd5000;
        frq_n    = {32'd0, 32'd0, 32'd0, 32'd0, 32'd0, 32'd0, 32'd3, 32'd1000};
        frq_m    = {32'd1, 32'd1, 32'd1, 32'd1, 32'd1, 32'd0, 32'd7, 32'd100000000};
        frq_ok   = 8'b1111_1011;                                      // CH3 sin dos flancos

        repeat (20) @(posedge clk);
        rst = 1'b0;
        #2000;

        comprobar(cmd_mask == 8'h0F && cfg_src == 32'hB731A631 && cfg_edge == 16'h0055 &&
                  cfg_filt == 64'd0 && freq_gate_ms == 32'd1000 && gate_dly_ms == 0 &&
                  warn_ms == 0 && man_gate_ms == 0, "valores por defecto (sec. 8 y 11, NUM_CH = 4)");

        // 1. *IDN?
        s0 = n_snap;
        enviar("*IDN?");
        esperar("IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0");
        comprobar(n_snap == s0 + 1, "un snap por linea (el LF tras el CR no genera otro)");
        dl = (t_ult_snap - t_eol) / TBIT;
        $display("       snap a %0.3f bits del inicio del CR", dl);
        comprobar(dl > 9.0 && dl < 10.0, "snap en el fin de linea (bit de parada del CR)");

        // 2. COUNT?
        enviar("COUNT?");
        esperar("CNT T=1.234567890 C1=0 C2=1 C3=1234567890 C4=1099511627775");
        enviar("COUNT? 5");
        esperar("ERR 2");
        esperar("!ALM 00001000");     // primer ERR: bit nuevo [3]
        enviar("count? 3");
        esperar("CNT T=1.234567890 C3=1234567890");

        // 3. FREQ?
        enviar("FREQ? 1");
        esperar("FRQ1=1000.000 N=1000 M=100000000");
        enviar("FREQ? 2");
        esperar("FRQ2=42857142.857 N=3 M=7");
        enviar("FREQ? 3");
        esperar("FRQ3=NAN");
        enviar("FREQ?");
        esperar("FRQ1=1000.000 N=1000 M=100000000");
        esperar("FRQ2=42857142.857 N=3 M=7");
        esperar("FRQ3=NAN");
        esperar("FRQ4=0.000 N=0 M=1");
        enviar("FREQ? 5");
        esperar("ERR 2");
        // ventana que cambia entre la lectura de M y la de N: se relee
        cambiar_ventana = 1'b1;
        enviar("FREQ? 1");
        esperar("FRQ1=4000.000 N=2000 M=50000000");
        comprobar(cambiar_ventana == 1'b0 && n_reintento == 2, "cambio de ventana: M no coincide y se relee (2 comprobaciones)");

        // 4. GATE ocupado -> ERR 4
        estado = 2'd2;
        g0 = n_gate;
        enviar("GATE 1000");
        esperar("ERR 4");
        comprobar(n_gate == g0, "GATE ocupado no genera cmd_gate");
        comprobar(n_err == 3, "err_cmd da un pulso por ERR");
        estado = 2'd0;

        // 5. comando desconocido
        enviar("FOO");
        esperar("ERR 1");
        enviar("STAT");
        esperar("ERR 1");

        // 6. GATE valido con lista
        enviar("GATE 2500 1,3");
        esperar("OK");
        comprobar(n_gate == g0 + 1 && gate_ms == 32'd2500 && cmd_mask == 8'h05, "GATE 2500 1,3");
        enviar("GATE 0");
        esperar("ERR 2");
        enviar("GATE 2592000001");
        esperar("ERR 2");
        enviar("GATE 99999999999");
        esperar("ERR 2");
        enviar("START 1,5");
        esperar("ERR 2");
        enviar("GATE:DEL 2592000000");
        esperar("OK");
        enviar("GATE:DEL 2592000001");
        esperar("ERR 2");
        comprobar(gate_dly_ms == 32'd2592000000, "GATE:DEL 2592000000");
        enviar("GATE 10 1,,3");
        esperar("ERR 2");

        // 7. STAT?
        enviar("STAT?");
        esperar("STAT EST=IDLE MODO=AUTO CH=1,3 T=1.234567890 REST=5000 ALM=00001000");
        estado = 2'd1; mask_activa = 8'h0A;
        enviar("stat?");
        esperar("STAT EST=ARM MODO=AUTO CH=2,4 T=1.234567890 REST=5000 ALM=00001000");
        estado = 2'd0;

        // 8. canales
        enviar("CH:EDGE 2 b");
        esperar("OK");
        enviar("CH:FILT 2 255");
        esperar("OK");
        enviar("CH? 2");
        esperar("CH2 SRC=3 EDGE=B FILT=255");
        enviar("CH:SRC 8 12");
        esperar("ERR 2");
        enviar("CH? 9");
        esperar("ERR 2");
        enviar("FREQ:GATE 40001");
        esperar("ERR 2");
        enviar("freq:gate 40000");
        esperar("OK");
        comprobar(freq_gate_ms == 32'd40000 && cfg_edge == 16'h005D && cfg_filt[15:8] == 8'hFF,
                  "configuracion de canales y ventana");

        // 9. linea demasiado larga
        enviar("XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX");
        esperar("ERR 5");

        // 10. modo manual
        modo_manual = 1'b1;
        st0 = n_start;
        enviar("START");
        esperar("ERR 3");
        comprobar(n_start == st0, "START en manual no genera cmd_start");
        modo_manual = 1'b0;
        enviar("START 4");
        esperar("OK");
        comprobar(n_start == st0 + 1 && cmd_mask == 8'h08, "START 4");

        // 11. mensajes espontaneos
        @(posedge clk) evt_fin = 1'b1;
        @(posedge clk) evt_fin = 1'b0;
        esperar("!FIN T=0.000000010 C1=7 C2=0 C3=0 C4=0");
        enviar("FINAL? 1");
        esperar("FIN T=0.000000010 C1=7");
        enviar("GATE:WARN 250");
        esperar("OK");
        @(posedge clk) begin evt_warn = 1'b1; evt_modo = 1'b1; end
        @(posedge clk) begin evt_warn = 1'b0; evt_modo = 1'b0; end
        esperar("!WARN REST=250");
        esperar("!MODO AUTO");

        // 12. linea vacia y solo espacios: sin respuesta y sin snap
        s0 = n_snap;
        enviar("   ");
        silencio(100);
        comprobar(n_snap == s0, "linea vacia sin snap");

        // 13. ALM? / ALM:CLR
        enviar("ALM?");
        esperar("ALM 00001000");
        a0 = n_aclr;
        enviar("ALM:CLR");
        esperar("OK");
        comprobar(n_aclr == a0 + 1 && alm_uart == 8'd0, "ALM:CLR");

        // 14. *RST
        st0 = n_stop; c0 = n_clr;
        enviar("*RST");
        esperar("OK");
        comprobar(n_stop == st0 + 1 && n_clr == c0 + 1 && cmd_mask == 8'h0F &&
                  cfg_edge == 16'h0055 && freq_gate_ms == 32'd1000 && warn_ms == 0,
                  "*RST: STOP, CLR y configuracion por defecto");

        // 15. HELP?
        enviar("HELP?");
        esperar("*IDN? *RST HELP? STAT? START STOP CLR GATE GATE:DEL GATE:WARN GATE:MAN COUNT? FINAL? FREQ? FREQ:GATE CH:EDGE CH:SRC CH:FILT CH? ALM? ALM:CLR");

        silencio(200);
        if (errores == 0) $display("RESULTADO: PASA");
        else              $display("RESULTADO: FALLA (%0d errores)", errores);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("RESULTADO: FALLA (tiempo limite)");
        $finish;
    end
endmodule
