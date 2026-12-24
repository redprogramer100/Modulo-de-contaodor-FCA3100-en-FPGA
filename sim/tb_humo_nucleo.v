// Banco de humo minimo de nucleo_medicion (no es el banco de verificacion).
// CLK_HZ = 1_000_000 -> 1 ms = 1000 ciclos de 10 ns.
`timescale 1ns/1ps
module tb_humo_nucleo;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 1;

    reg [11:0] in_i = 0;
    reg cmd_start = 0, cmd_gate = 0, cmd_stop = 0, cmd_clr = 0, snap = 0, alm_clr = 0;
    reg [7:0]  cmd_mask = 8'h07;
    reg [31:0] gate_ms = 2, gate_dly_ms = 0, warn_ms = 1, freq_gate_ms = 1, man_gate_ms = 0;
    wire [31:0] cfg_src  = {4'd11, 4'd7, 4'd3, 4'd1, 4'd10, 4'd6, 4'd2, 4'd0};
    wire [15:0] cfg_edge = {8{2'b01}};
    wire [63:0] cfg_filt = 64'd0;

    wire [1:0] estado; wire modo_manual; wire [7:0] mask_activa;
    reg [2:0] rd_canal = 0; reg [1:0] rd_campo = 0; wire [39:0] rd_dato;
    wire [47:0] t_snap, t_fin; wire [31:0] rest_ms_snap;
    wire [7:0] frq_ok; wire evt_fin, evt_warn, evt_modo; wire [7:0] alm;

    nucleo_medicion #(.CLK_HZ(1_000_000), .NUM_CH(4), .SEL_MANUAL_NIVEL(0)) dut (
        .clk(clk), .rst(rst), .pll_locked(1'b1), .in_i(in_i),
        .sw_selector_i(1'b1), .btn_inicio_n(1'b1), .btn_final_n(1'b1), .btn_reset_n(1'b1),
        .cmd_start(cmd_start), .cmd_gate(cmd_gate), .cmd_stop(cmd_stop), .cmd_clr(cmd_clr),
        .cmd_mask(cmd_mask), .gate_ms(gate_ms), .gate_dly_ms(gate_dly_ms), .warn_ms(warn_ms),
        .freq_gate_ms(freq_gate_ms), .man_gate_ms(man_gate_ms),
        .cfg_src(cfg_src), .cfg_edge(cfg_edge), .cfg_filt(cfg_filt), .snap(snap), .alm_clr(alm_clr),
        .estado(estado), .modo_manual(modo_manual), .mask_activa(mask_activa),
        .rd_canal(rd_canal), .rd_campo(rd_campo), .rd_dato(rd_dato),
        .t_snap(t_snap), .t_fin(t_fin),
        .rest_ms_snap(rest_ms_snap), .frq_ok(frq_ok),
        .evt_fin(evt_fin), .evt_warn(evt_warn), .evt_modo(evt_modo), .alm_nucleo(alm), .tick_1ms_o());

    // entradas: periodos de 10, 7 y 13 ciclos (cambian en el flanco de bajada)
    integer c0 = 0, c2 = 0, c6 = 0;
    always @(negedge clk) begin
        c0 = (c0 + 1) % 10; c2 = (c2 + 1) % 7; c6 = (c6 + 1) % 13;
        in_i[0] <= (c0 < 5); in_i[2] <= (c2 < 3); in_i[6] <= (c6 < 6);
    end

    integer errores = 0, nwarn = 0;
    always @(posedge clk) if (evt_warn) nwarn = nwarn + 1;

    task pulso_cmd; input integer cual; begin
        @(negedge clk);
        case (cual) 0: cmd_start = 1; 1: cmd_gate = 1; 2: cmd_stop = 1; 3: cmd_clr = 1; 4: snap = 1; endcase
        @(negedge clk); cmd_start = 0; cmd_gate = 0; cmd_stop = 0; cmd_clr = 0; snap = 0;
    end endtask

    // lectura por el puerto: dato valido 1 ciclo despues de la direccion
    reg [39:0] leido;
    task lee; input [2:0] ch; input [1:0] campo; begin
        @(negedge clk); rd_canal = ch; rd_campo = campo;
        @(negedge clk); leido = rd_dato;
    end endtask
    reg [39:0] n1, m1;
    task lee_nm; input [2:0] ch; begin
        lee(ch, 2); n1 = leido; lee(ch, 3); m1 = leido;
    end endtask

    task revisa; input [255:0] que; input [63:0] v, lo, hi; begin
        if (v < lo || v > hi) begin errores = errores + 1;
            $display("FALLA %0s = %0d (esperado %0d..%0d)", que, v, lo, hi); end
        else $display("ok    %0s = %0d", que, v);
    end endtask

    initial begin
        repeat (20) @(negedge clk); rst = 0;
        repeat (20) @(negedge clk);   // copia de valores finales tras el reset
        // 1) compuerta de 2 ms sin retardo
        pulso_cmd(1);
        repeat (1000) @(negedge clk);
        pulso_cmd(4);
        @(negedge clk);
        revisa("snap t", t_snap, 999, 1001);
        revisa("snap rest", rest_ms_snap, 1, 1);
        lee(0,0); revisa("snap C1 vs t/10", leido, t_snap/10 - 1, t_snap/10 + 1);
        @(posedge evt_fin); @(negedge clk);
        revisa("fin t", t_fin, 2000, 2000);
        lee(0,1); revisa("fin C1", leido, 200, 200);
        lee(1,1); revisa("fin C2", leido, 285, 286);
        lee(2,1); revisa("fin C3", leido, 153, 154);
        lee(3,1); revisa("fin C4 (fuera de mascara)", leido, 0, 0);
        revisa("estado FIN", estado, 3, 3);
        revisa("avisos", nwarn, 1, 1);
        // 2) frecuencia (ventana de 1 ms)
        repeat (2500) @(negedge clk);
        revisa("frq_ok", frq_ok, 7, 7);
        lee_nm(3); revisa("frq C4 sin senal N", n1, 0, 0);
        lee_nm(5); revisa("frq canal 6 inexistente", n1 + m1, 0, 0);
        lee_nm(0); revisa("frq C1 N", n1, 98, 100); revisa("frq C1 M-10N", m1 - 10*n1, 0, 0);
        lee_nm(1); revisa("frq C2 M-7N", m1 - 7*n1, 0, 0);
        lee_nm(2); revisa("frq C3 M-13N", m1 - 13*n1, 0, 0);
        // 3) GATE con retardo de 1 ms
        gate_dly_ms = 1; gate_ms = 1;
        pulso_cmd(1);
        revisa("estado ARM", estado, 1, 1);
        @(posedge evt_fin); @(negedge clk);
        revisa("fin t (retardo)", t_fin, 1000, 1000);
        lee(0,1); revisa("fin C1 (retardo)", leido, 100, 100);
        // 4) START / STOP
        pulso_cmd(0);
        repeat (777) @(negedge clk);
        pulso_cmd(2);
        @(posedge evt_fin); @(negedge clk);
        revisa("libre t", t_fin, 776, 780);
        lee(0,1); revisa("libre C1 vs t/10", leido, t_fin/10 - 1, t_fin/10 + 1);
        // 4b) START inmediatamente despues de STOP (queda pendiente)
        pulso_cmd(0);
        repeat (500) @(negedge clk);
        pulso_cmd(2);
        pulso_cmd(0);
        @(posedge evt_fin); @(negedge clk);
        lee(0,1); revisa("stop+start fin C1", leido, 49, 51);
        revisa("stop+start estado CONT", estado, 2, 2);
        repeat (300) @(negedge clk);
        pulso_cmd(2);
        @(posedge evt_fin); @(negedge clk);
        lee(0,1); revisa("segunda medicion C1", leido, 29, 31);
        revisa("segunda medicion t", t_fin, 295, 305);
        // 5) CLR
        pulso_cmd(3);
        repeat (10) @(negedge clk);   // copia de ceros a la RAM de finales
        revisa("clr estado", estado, 0, 0);
        lee(0,1); revisa("clr fin", leido + t_fin, 0, 0);
        revisa("alarmas", alm, 0, 0);
        if (errores == 0) $display("RESULTADO: PASA tb_humo_nucleo");
        else              $display("RESULTADO: FALLA tb_humo_nucleo (%0d errores)", errores);
        $finish;
    end
    initial begin #2000000; $display("RESULTADO: FALLA tb_humo_nucleo (tiempo limite)"); $finish; end
endmodule
