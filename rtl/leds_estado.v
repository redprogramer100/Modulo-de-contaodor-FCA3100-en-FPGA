// ============================================================================
// leds_estado: patrones de los 5 LED (activos en bajo), sec. 9.
//   CONTANDO   : fijo en CONT, 4 Hz en ARM.
//   SIN CONTAR : fijo en IDLE, 1 Hz en FIN.
//   ERROR      : destello de ERR_MS con err_cmd (tiene prioridad); si no,
//                2 Hz con cualquier alarma activa.
//   MANUAL     : modo manual.   AUTOMATICO: modo automatico, se apaga
//                ACT_MS con cada pulso de actividad.
// tick_1ms: base de 1 ms (de nucleo_medicion).
// Tras rst los 5 LED se encienden LAMP_MS (prueba de lamparas).
// Puertos: estado (0 IDLE,1 ARM,2 CONT,3 FIN), modo_manual, alarma (OR de
//   las alarmas), err_cmd y actividad (pulsos), led_*_n.
// Latencia: 1 ciclo (salidas registradas).
// ============================================================================
module leds_estado #(
    parameter LAMP_MS = 300,
    parameter ERR_MS  = 200,
    parameter ACT_MS  = 50
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       tick_1ms,
    input  wire [1:0] estado,
    input  wire       modo_manual,
    input  wire       alarma,
    input  wire       err_cmd,
    input  wire       actividad,
    output reg        led_contando_n,
    output reg        led_error_n,
    output reg        led_sin_contar_n,
    output reg        led_manual_n,
    output reg        led_auto_n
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

    localparam integer LW = clog2(LAMP_MS + 1);
    localparam integer EW = clog2(ERR_MS + 1);
    localparam integer AW = clog2(ACT_MS + 1);
    wire [31:0]   lamp32 = LAMP_MS;
    wire [31:0]   err32  = ERR_MS;
    wire [31:0]   act32  = ACT_MS;
    wire [LW-1:0] LAMP_V = lamp32[LW-1:0];
    wire [EW-1:0] ERR_V  = err32[EW-1:0];
    wire [AW-1:0] ACT_V  = act32[AW-1:0];
    localparam [1:0] IDLE = 2'd0, ARM = 2'd1, CONT = 2'd2, FIN = 2'd3;

    wire tick = tick_1ms;

    // fases de 125 ms: fase[0] 4 Hz, fase[1] 2 Hz, fase[2] 1 Hz
    reg [6:0] c125;
    reg [2:0] fase;
    always @(posedge clk) begin
        if (rst) begin
            c125 <= 7'd0;
            fase <= 3'd0;
        end else if (tick) begin
            if (c125 == 7'd124) begin
                c125 <= 7'd0;
                fase <= fase + 3'd1;
            end else begin
                c125 <= c125 + 7'd1;
            end
        end
    end
    wire on4 = ~fase[0];
    wire on2 = ~fase[1];
    wire on1 = ~fase[2];

    reg [LW-1:0] c_lamp;
    reg [EW-1:0] c_err;
    reg [AW-1:0] c_act;
    always @(posedge clk) begin
        if (rst) begin
            c_lamp <= LAMP_V;
            c_err  <= {EW{1'b0}};
            c_act  <= {AW{1'b0}};
        end else begin
            if (tick && c_lamp != {LW{1'b0}}) c_lamp <= c_lamp - 1'b1;
            if (err_cmd)                          c_err  <= ERR_V;
            else if (tick && c_err != {EW{1'b0}}) c_err  <= c_err - 1'b1;
            if (actividad)                        c_act  <= ACT_V;
            else if (tick && c_act != {AW{1'b0}}) c_act  <= c_act - 1'b1;
        end
    end

    wire lamp = (c_lamp != {LW{1'b0}});

    wire on_cont  = (estado == CONT) | ((estado == ARM) & on4);
    wire on_sin   = (estado == IDLE) | ((estado == FIN) & on1);
    wire on_err   = (c_err != {EW{1'b0}}) | (alarma & on2);
    wire on_man   = modo_manual;
    wire on_auto  = ~modo_manual & (c_act == {AW{1'b0}});

    always @(posedge clk) begin
        if (rst) begin
            led_contando_n   <= 1'b0;
            led_error_n      <= 1'b0;
            led_sin_contar_n <= 1'b0;
            led_manual_n     <= 1'b0;
            led_auto_n       <= 1'b0;
        end else begin
            led_contando_n   <= ~(lamp | on_cont);
            led_error_n      <= ~(lamp | on_err);
            led_sin_contar_n <= ~(lamp | on_sin);
            led_manual_n     <= ~(lamp | on_man);
            led_auto_n       <= ~(lamp | on_auto);
        end
    end

endmodule
