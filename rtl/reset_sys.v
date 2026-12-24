// ============================================================================
// reset_sys: genera el reset interno rst (sincrono, activo alto).
// rst = 1 mientras el PLL no esta enganchado, durante 16 ciclos despues de
// enganchar, y desde que el boton RESET lleva LARGO_MS pulsado hasta que se
// suelta y queda suelto DEB_MS (asi el sistema no ve la liberacion del boton
// y no se genera ademas un borrado corto).
// Puertos: clk (100 MHz), locked_i (del PLL, asincrono), btn_reset_n
//          (asincrono, activo bajo), rst_o.
// Latencia: locked_i -> rst_o 3 ciclos (2FF + registro de salida).
// Estos registros no dependen de rst (lo generan); arrancan en 0 por la
// configuracion de la FPGA.
// ============================================================================
module reset_sys #(
    parameter CLK_HZ   = 100_000_000,
    parameter LARGO_MS = 2000,
    parameter DEB_MS   = 20
) (
    input  wire clk,
    input  wire locked_i,
    input  wire btn_reset_n,
    output reg  rst_o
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

    localparam integer P   = (CLK_HZ / 1000 < 1) ? 1 : CLK_HZ / 1000;
    localparam integer PW  = clog2(P);
    localparam integer LW  = clog2(LARGO_MS + 1);
    localparam integer DW  = clog2(DEB_MS + 1);

    // sincronizadores
    reg lk_m  /* synthesis preserve */ = 1'b0;
    reg lk_s  /* synthesis preserve */ = 1'b0;
    reg bt_m  /* synthesis preserve */ = 1'b1;
    reg bt_s  /* synthesis preserve */ = 1'b1;
    always @(posedge clk) begin
        lk_m <= locked_i;
        lk_s <= lk_m;
        bt_m <= btn_reset_n;
        bt_s <= bt_m;
    end

    // reset de encendido: 16 ciclos tras el enganche
    reg [3:0] por = 4'd0;
    always @(posedge clk) begin
        if (!lk_s)
            por <= 4'd0;
        else if (por != 4'hF)
            por <= por + 4'd1;
    end

    // base de 1 ms
    reg [PW-1:0] presc = {PW{1'b0}};
    wire tick = (presc == P - 1);
    always @(posedge clk) begin
        if (tick) presc <= {PW{1'b0}};
        else      presc <= presc + 1'b1;
    end

    // pulsacion larga
    reg [LW-1:0] t_pul = {LW{1'b0}};
    reg [DW-1:0] t_sol = {DW{1'b0}};
    reg          largo = 1'b0;
    always @(posedge clk) begin
        if (!lk_s) begin
            t_pul <= {LW{1'b0}};
            t_sol <= {DW{1'b0}};
            largo <= 1'b0;
        end else if (!bt_s) begin          // pulsado
            t_sol <= {DW{1'b0}};
            if (tick && t_pul != LARGO_MS)
                t_pul <= t_pul + 1'b1;
            if (t_pul == LARGO_MS)
                largo <= 1'b1;
        end else begin                     // suelto
            t_pul <= {LW{1'b0}};
            if (tick && t_sol != DEB_MS)
                t_sol <= t_sol + 1'b1;
            if (t_sol == DEB_MS)
                largo <= 1'b0;
        end
    end

    initial rst_o = 1'b1;
    always @(posedge clk)
        rst_o <= (!lk_s) | (por != 4'hF) | largo;

endmodule
