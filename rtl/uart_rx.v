// uart_rx: receptor UART 8N1 con sobremuestreo 16x.
// - Sincronizador de 2 FF en rx_i (reposo en 1).
// - Tick de 16x por acumulador de fase (NCO) de 20 bits: error de baudios < 0.01 %.
// - Cada bit se decide por voto mayoritario de 3 muestras (ticks 6, 7 y 8 del bit).
// - Bit de arranque falso (voto = 1) se descarta sin error.
// - Bit de parada en 0: pulso err_trama y el byte se descarta.
// Puertos: dato/valido (pulso de 1 ciclo a la mitad del bit de parada), err_trama (pulso).
// Latencia: el dato sale ~9/16 de bit despues del inicio del bit de parada.
// Requisito: 16*BAUD < CLK_HZ.
module uart_rx #(
    parameter CLK_HZ = 100_000_000,
    parameter BAUD   = 115200
) (
    input            clk,
    input            rst,
    input            rx_i,
    output reg [7:0] dato,
    output reg       valido,
    output reg       err_trama
);
    localparam integer ACC_W = 20;
    localparam [47:0]  INC   = ((BAUD * 16) * 48'd1048576 + CLK_HZ / 2) / CLK_HZ;

    // sincronizador
    reg s1 /* synthesis preserve */;
    reg s2 /* synthesis preserve */;
    always @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
        end else begin
            s1 <= rx_i;
            s2 <= s1;
        end
    end

    // NCO de 16x
    reg [ACC_W-1:0] acc;
    reg             tick;
    always @(posedge clk) begin
        if (rst) begin
            acc  <= {ACC_W{1'b0}};
            tick <= 1'b0;
        end else begin
            {tick, acc} <= {1'b0, acc} + INC[ACC_W:0];
        end
    end

    reg       activo;
    reg [3:0] cnt;      // tick dentro del bit
    reg [3:0] nbit;     // 0 arranque, 1..8 datos, 9 parada
    reg [2:0] mu;       // tres muestras
    reg [7:0] sh;
    wire voto = (mu[0] & mu[1]) | (mu[1] & mu[2]) | (mu[0] & mu[2]);

    always @(posedge clk) begin
        valido    <= 1'b0;
        err_trama <= 1'b0;
        if (rst) begin
            activo <= 1'b0;
            cnt    <= 4'd0;
            nbit   <= 4'd0;
            mu     <= 3'b111;
            sh     <= 8'd0;
            dato   <= 8'd0;
        end else if (!activo) begin
            if (!s2) begin
                activo <= 1'b1;
                cnt    <= 4'd0;
                nbit   <= 4'd0;
            end
        end else if (tick) begin
            cnt <= cnt + 4'd1;
            if (cnt == 4'd6 || cnt == 4'd7 || cnt == 4'd8)
                mu <= {mu[1:0], s2};
            if (cnt == 4'd9) begin
                if (nbit == 4'd0) begin
                    if (voto) activo <= 1'b0;          // arranque falso
                end else if (nbit <= 4'd8) begin
                    sh <= {voto, sh[7:1]};             // LSB primero
                end else begin
                    activo <= 1'b0;
                    if (voto) begin
                        dato   <= sh;
                        valido <= 1'b1;
                    end else begin
                        err_trama <= 1'b1;
                    end
                end
            end
            if (cnt == 4'd15)
                nbit <= nbit + 4'd1;
        end
    end
endmodule
