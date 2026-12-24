// ============================================================================
// nucleo_medicion: todo lo que mide (sec. 6 con los cambios de la sec. 11).
// NUM_CH canales (1..8): entrada_canal -> canal_contador y medidor_frec. Un
// unico temporizador_gate y un unico control_conteo: la compuerta abre y
// cierra en el mismo ciclo en todos los canales, y snap / fin copian todos
// los canales y el tiempo en el mismo flanco.
// Puertos agregados: pll_locked (entrada, para la alarma [5]) y tick_1ms_o
// (salida: base de 1 ms compartida con leds_estado; se pone en fase al
// armar/abrir la compuerta, salto < 1 ms sin importancia para los LED).
// Puerto de lectura (sec. 11.2): rd_canal, rd_campo (0 snap, 1 fin, 2 N,
//   3 M) -> rd_dato valido RD_LAT ciclos despues (1 por defecto). Canal >=
//   NUM_CH da 0.
// Frecuencia: ventana global de freq_gate_ms ms (1..65535; 0 = 1 ms), libre,
//   independiente del estado de conteo. En win_tick todos los canales dejan
//   de aceptar flancos en el mismo ciclo (cierre coherente); luego N y M de
//   cada canal se desplazan por una cadena hacia el canal 0 y se escriben en
//   una RAM (2*NUM_CH ciclos); despues todos los canales abren la ventana
//   nueva en el mismo ciclo. Tiempo muerto: 2*NUM_CH+1 ciclos por ventana.
//   frq_ok se copia en win_tick. Un par N/M de un canal se reescribe en 2
//   ciclos seguidos: el interprete debe leer N y M sin un win_tick en medio
//   (o releer).
// Cambio de configuracion: se guarda una copia registrada de
//   freq_gate_ms[15:0] y de cfg_src/cfg_edge/cfg_filt de los NC canales; un
//   solo comparador da el pulso cfg_cambio (1 ciclo despues de la escritura).
//   Con cfg_cambio la ventana en curso se descarta en todos los canales a la
//   vez (sin win_tick: frq_ok, N/M guardados y la alarma de perdida de senal
//   no se tocan) y empieza una nueva de freq_gate_ms+1 ticks (dura entre
//   freq_gate_ms y freq_gate_ms+1 ms, porque la base de 1 ms no se pone en
//   fase). Si llega durante la copia de N/M, la copia termina y la ventana
//   nueva empieza al acabar la copia.
// Alarmas (se mantienen hasta alm_clr):
//   [0] desborde de algun contador.
//   [1] perdida de senal: en un tick de ventana, con la ventana entera en
//       CONT, un canal de mask_activa con flanco configurado no tuvo flancos.
//   [5] desenganche del PLL: no la borra rst; solo alm_clr.
// Valores finales: al cerrar, los contadores quedan quietos y se copian uno
//   por ciclo a una RAM (NUM_CH ciclos). Mientras tanto control_conteo deja
//   pendiente cualquier inicio. CLR y rst copian los contadores ya en cero
//   (asi los valores finales quedan en 0). evt_fin sale al terminar la copia.
// Latencias: snap en el ciclo k: datos de snap validos desde k+1.
//   evt_fin: datos fin ya validos (NUM_CH+2 ciclos despues de cerrar).
// ============================================================================
module nucleo_medicion #(
    parameter CLK_HZ           = 100_000_000,
    parameter NUM_CH           = 4,
    parameter SEL_MANUAL_NIVEL = 0,
    parameter DEB_MS           = 20,
    parameter LARGO_MS         = 2000,
    parameter RD_LAT           = 1      // 1: sec. 11.2; 2: rd_dato registrado
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         pll_locked,
    input  wire [11:0]  in_i,
    input  wire         sw_selector_i,
    input  wire         btn_inicio_n,
    input  wire         btn_final_n,
    input  wire         btn_reset_n,
    input  wire         cmd_start,
    input  wire         cmd_gate,
    input  wire         cmd_stop,
    input  wire         cmd_clr,
    input  wire [7:0]   cmd_mask,
    input  wire [31:0]  gate_ms,
    input  wire [31:0]  gate_dly_ms,
    input  wire [31:0]  warn_ms,
    input  wire [31:0]  freq_gate_ms,
    input  wire [31:0]  man_gate_ms,
    input  wire [31:0]  cfg_src,
    input  wire [15:0]  cfg_edge,
    input  wire [63:0]  cfg_filt,
    input  wire         snap,
    input  wire         alm_clr,
    input  wire [2:0]   rd_canal,
    input  wire [1:0]   rd_campo,
    output wire [39:0]  rd_dato,
    output wire [1:0]   estado,
    output wire         modo_manual,
    output wire [7:0]   mask_activa,
    output wire [47:0]  t_snap,
    output wire [47:0]  t_fin,
    output wire [31:0]  rest_ms_snap,
    output reg  [7:0]   frq_ok,
    output reg          evt_fin,
    output wire         evt_warn,
    output wire         evt_modo,
    output wire [7:0]   alm_nucleo,
    output wire         tick_1ms_o      // base de 1 ms (para leds_estado)
);

    localparam [1:0] CONT = 2'd2;
    localparam integer NC = (NUM_CH < 1) ? 1 : (NUM_CH > 8) ? 8 : NUM_CH;

    // ---------------------------------------------------------------- botones
    wire tick_1ms;
    wire b_inicio, b_final, b_reset_corto;
    botones #(
        .DEB_MS(DEB_MS), .LARGO_MS(LARGO_MS),
        .SEL_MANUAL_NIVEL(SEL_MANUAL_NIVEL)
    ) u_botones (
        .clk(clk), .rst(rst), .tick_1ms(tick_1ms),
        .sw_selector_i(sw_selector_i), .btn_inicio_n(btn_inicio_n),
        .btn_final_n(btn_final_n), .btn_reset_n(btn_reset_n),
        .modo_manual(modo_manual), .evt_modo(evt_modo),
        .p_inicio(b_inicio), .p_final(b_final), .p_reset_corto(b_reset_corto)
    );

    // ---------------------------------------------------------------- control
    wire dly_listo, gate_listo, fc_ocupado;
    wire gate_en, armar, abrir, cerrar, clr_all, temporizado, abrir_libre, fin_p;
    wire [7:0] mask_int;

    control_conteo u_control (
        .clk(clk), .rst(rst),
        .cmd_start(cmd_start), .cmd_gate(cmd_gate), .cmd_stop(cmd_stop),
        .cmd_clr(cmd_clr), .cmd_mask(cmd_mask),
        .gate_dly_ms(gate_dly_ms), .man_gate_ms(man_gate_ms),
        .modo_manual(modo_manual),
        .b_inicio(b_inicio), .b_final(b_final), .b_reset_corto(b_reset_corto),
        .dly_listo(dly_listo), .gate_listo(gate_listo), .ocupado(fc_ocupado),
        .estado(estado), .mask_activa(mask_int), .gate_en(gate_en),
        .armar(armar), .abrir(abrir), .cerrar(cerrar), .clr_all(clr_all),
        .temporizado(temporizado), .abrir_libre(abrir_libre),
        .fin_p(fin_p)
    );

    // bits de canales inexistentes en 0
    wire [7:0] mask_ch = (8'hFF >> (8 - NC));
    assign mask_activa = mask_int & mask_ch;

    temporizador_gate #(.CLK_HZ(CLK_HZ), .T_W(48)) u_temp (
        .clk(clk), .rst(rst),
        .armar(armar), .abrir(abrir), .cerrar(cerrar), .clr_all(clr_all),
        .temporizado(temporizado), .abrir_libre(abrir_libre),
        .modo_manual(modo_manual), .gate_en(gate_en),
        .dly_ms(gate_dly_ms), .gate_ms(gate_ms), .man_gate_ms(man_gate_ms),
        .warn_ms(warn_ms),
        .snap(snap), .fin(fin_p),
        .tick_1ms(tick_1ms),
        .dly_listo(dly_listo), .gate_listo(gate_listo), .evt_warn(evt_warn),
        .t_snap(t_snap), .t_fin(t_fin), .rest_ms_snap(rest_ms_snap)
    );

    wire clr_cnt = rst | clr_all | armar | abrir;

    // ------------------------------------------- marca de tiempo y ventana
    reg [31:0] ts;
    always @(posedge clk) begin
        if (rst) ts <= 32'd0;
        else     ts <= ts + 32'd1;
    end

    // deteccion de cambio de configuracion (un solo comparador)
    localparam integer CFG_W = 16 + 14 * NC;
    wire [CFG_W-1:0] cfg_vec = {freq_gate_ms[15:0], cfg_src[4*NC-1:0],
                                cfg_edge[2*NC-1:0], cfg_filt[8*NC-1:0]};
    reg  [CFG_W-1:0] cfg_q;
    reg              cfg_cambio;
    always @(posedge clk) begin
        cfg_q <= cfg_vec;
        if (rst) cfg_cambio <= 1'b0;
        else     cfg_cambio <= (cfg_vec != cfg_q);
    end

    reg  [16:0] win_ms;
    reg         copiando;
    wire        win_fin  = tick_1ms & (win_ms[16:1] == 16'd0);
    wire        win_tick = win_fin & ~copiando & ~cfg_cambio;
    wire        descarta = cfg_cambio & ~copiando;
    always @(posedge clk) begin
        if (rst)
            win_ms <= 17'd1;
        else if (cfg_cambio)
            win_ms <= {1'b0, freq_gate_ms[15:0]} + 17'd1;
        else if (tick_1ms) begin
            if (win_ms[16:1] == 16'd0) win_ms <= {1'b0, freq_gate_ms[15:0]};
            else                       win_ms <= win_ms - 17'd1;
        end
    end

    // copia de N y M a la RAM: 2 ciclos por canal (N y luego M)
    reg  [3:0] cp_idx;
    reg        reinicia;
    wire       cp_ult   = (cp_idx == 2 * NC - 1);
    wire       desplaza = copiando & cp_idx[0];
    always @(posedge clk) begin
        if (rst) begin
            copiando <= 1'b0;
            cp_idx   <= 4'd0;
            reinicia <= 1'b0;
        end else begin
            reinicia <= copiando & cp_ult;
            if (win_tick) begin
                copiando <= 1'b1;
                cp_idx   <= 4'd0;
            end else if (copiando) begin
                if (cp_ult) copiando <= 1'b0;
                cp_idx <= cp_idx + 4'd1;
            end
        end
    end

    // ---------------------------------------------------------------- canales
    wire [NC-1:0]    ovf, vacio, edge_on, hay, dos;
    wire [40*NC-1:0] c_snap, c_cnt;
    wire [32*NC+31:0] n_bus, m_bus;   // canal NC = 0 (fin de la cadena)
    assign n_bus[32*NC +: 32] = 32'd0;
    assign m_bus[32*NC +: 32] = 32'd0;

    genvar g;
    generate
        for (g = 0; g < NC; g = g + 1) begin : g_ch
            wire pulso;

            entrada_canal u_ent (
                .clk(clk), .rst(rst), .in_i(in_i),
                .cfg_src(cfg_src[4*g +: 4]),
                .cfg_edge(cfg_edge[2*g +: 2]),
                .cfg_filt(cfg_filt[8*g +: 8]),
                .pulso(pulso), .nivel()
            );

            canal_contador #(.W(40)) u_cnt (
                .clk(clk), .clr(clr_cnt), .pulso(pulso),
                .en(gate_en & mask_int[g]),
                .snap(snap),
                .cnt(c_cnt[40*g +: 40]),
                .cnt_snap(c_snap[40*g +: 40]),
                .ovf(ovf[g])
            );

            medidor_frec #(.W(32)) u_frq (
                .clk(clk), .rst(rst), .pulso(pulso), .ts(ts),
                .congela(copiando), .desplaza(desplaza), .reinicia(reinicia | descarta),
                .n_sig(n_bus[32*(g+1) +: 32]), .m_sig(m_bus[32*(g+1) +: 32]),
                .n(n_bus[32*g +: 32]), .m(m_bus[32*g +: 32]),
                .hay(hay[g]), .dos(dos[g])
            );

            assign vacio[g]   = win_tick & ~hay[g];
            assign edge_on[g] = |cfg_edge[2*g +: 2];
        end
    endgenerate

    wire [7:0] dos8 = dos;   // extension con ceros
    always @(posedge clk) begin
        if (rst)           frq_ok <= 8'd0;
        else if (win_tick) frq_ok <= dos8;
    end

    // ------------------------------------------------- RAM de frecuencia
    // direccion {canal, 0 = N / 1 = M}
    reg [31:0] frq_ram [0:15] /* synthesis ramstyle = "no_rw_check, M4K" */;
    reg [31:0] frq_q;
    wire [3:0] wr_dir  = {cp_idx[3:1], cp_idx[0]};
    wire [31:0] wr_dat = cp_idx[0] ? m_bus[31:0] : n_bus[31:0];
    always @(posedge clk) begin
        if (copiando)
            frq_ram[wr_dir] <= wr_dat;
        frq_q <= frq_ram[{rd_canal, rd_campo[0]}];
    end

    // ------------------------------------------- copia de valores finales
    // pedido: fin_p (cierre) o clr_d (CLR / rst: contadores ya en cero)
    reg        clr_d, fc_act, fc_evt, fc_hecho;
    reg  [2:0] fc_idx;
    wire       fc_ult = (fc_idx == NC - 1);
    // ocupado = fin_p | clr_all | clr_d | fc_act, con todo menos clr_all
    // calculado un ciclo antes en un registro (camino critico hacia go)
    reg ocup_r;
    always @(posedge clk)
        ocup_r <= rst | cerrar | clr_all | fin_p | clr_d | (fc_act & ~fc_ult);
    assign fc_ocupado = ocup_r | clr_all;

    wire [39:0] c_cnt_x [0:7];
    wire [39:0] c_snap_x [0:7];
    generate
        for (g = 0; g < 8; g = g + 1) begin : g_rd
            if (g < NC) begin : g_si
                assign c_cnt_x[g]  = c_cnt[40*g +: 40];
                assign c_snap_x[g] = c_snap[40*g +: 40];
            end else begin : g_no
                assign c_cnt_x[g]  = 40'd0;
                assign c_snap_x[g] = 40'd0;
            end
        end
    endgenerate

    always @(posedge clk) begin
        clr_d    <= rst | clr_all;
        fc_hecho <= fc_act & fc_ult & fc_evt & ~clr_all;
        evt_fin  <= fc_hecho & ~clr_all;
        if (fin_p || clr_d) begin
            fc_act <= 1'b1;
            fc_idx <= 3'd0;
            fc_evt <= fin_p & ~clr_d;
        end else if (fc_act) begin
            if (fc_ult) begin
                fc_act <= 1'b0;
                fc_idx <= 3'd0;
            end else begin
                fc_idx <= fc_idx + 3'd1;
            end
        end
    end

    reg [39:0] fin_ram [0:7] /* synthesis ramstyle = "no_rw_check, M4K" */;
    reg [39:0] fin_q;
    always @(posedge clk) begin
        if (fc_act)
            fin_ram[fc_idx] <= c_cnt_x[fc_idx];
        fin_q <= fin_ram[rd_canal];
    end

    // canales inexistentes: la RAM nunca se escribe y vale 0
    integer k;
    initial begin
        for (k = 0; k < 8; k = k + 1)  fin_ram[k] = 40'd0;
        for (k = 0; k < 16; k = k + 1) frq_ram[k] = 32'd0;
    end

    // ------------------------------------------------- puerto de lectura
    reg [39:0] cnt_q;
    reg [1:0]  campo_q;
    always @(posedge clk) begin
        cnt_q   <= c_snap_x[rd_canal];
        campo_q <= rd_campo;
    end

    // Con RD_LAT = 1 rd_dato sale de la RAM (tco ~4-5 ns) y de un mux de 3
    // entradas: el interprete debe registrarlo sin logica delante.
    wire [39:0] rd_mux = campo_q[1] ? {8'd0, frq_q} :
                         campo_q[0] ? fin_q : cnt_q;
    generate
        if (RD_LAT >= 2) begin : g_rd2
            reg [39:0] rd_r;
            always @(posedge clk) rd_r <= rd_mux;
            assign rd_dato = rd_r;
        end else begin : g_rd1
            assign rd_dato = rd_mux;
        end
    endgenerate

    // ---------------------------------------------------------------- alarmas
    reg vent_cont;
    always @(posedge clk) begin
        if (rst || estado != CONT)       vent_cont <= 1'b0;
        else if (win_tick || descarta)   vent_cont <= 1'b1;
    end

    reg alm0, alm1;
    always @(posedge clk) begin
        if (rst || alm_clr) begin
            alm0 <= 1'b0;
            alm1 <= 1'b0;
        end else begin
            if (|ovf) alm0 <= 1'b1;
            if (vent_cont && estado == CONT &&
                |(vacio & mask_int[NC-1:0] & edge_on))
                alm1 <= 1'b1;
        end
    end

    // PLL: estos registros no usan rst
    reg lk_m  /* synthesis preserve */ = 1'b0;
    reg lk_s  /* synthesis preserve */ = 1'b0;
    reg pll_visto = 1'b0;
    reg alm5      = 1'b0;
    always @(posedge clk) begin
        lk_m <= pll_locked;
        lk_s <= lk_m;
        if (lk_s) pll_visto <= 1'b1;
        if (alm_clr && !rst)         alm5 <= 1'b0;
        else if (pll_visto && !lk_s) alm5 <= 1'b1;
    end

    assign alm_nucleo = {2'b00, alm5, 3'b000, alm1, alm0};
    assign tick_1ms_o = tick_1ms;

endmodule
