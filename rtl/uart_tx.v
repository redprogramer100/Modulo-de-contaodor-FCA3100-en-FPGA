// uart_tx: transmisor UART 8N1.
// - Tick de baudios por acumulador de fase (NCO) de 20 bits.
// - cargar (pulso) con listo = 1 toma dato; el bit de arranque empieza en el siguiente tick.
// - listo vuelve a 1 al empezar el bit de parada, asi un byte nuevo sigue sin bit extra.
// Latencia: de cargar al flanco del bit de arranque, 0 a 1 periodo de bit.
module uart_tx #(
    parameter CLK_HZ = 100_000_000,
    parameter BAUD   = 115200
) (
    input        clk,
    input        rst,
    input  [7:0] dato,
    input        cargar,
    output reg   tx_o,
    output       listo
);
    localparam integer ACC_W = 20;
    localparam [47:0]  INC   = (BAUD * 48'd1048576 + CLK_HZ / 2) / CLK_HZ;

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

    reg       ocupado;
    reg [9:0] sh;
    reg [3:0] n;
    assign listo = ~ocupado;

    always @(posedge clk) begin
        if (rst) begin
            ocupado <= 1'b0;
            sh      <= 10'h3FF;
            n       <= 4'd0;
            tx_o    <= 1'b1;
        end else begin
            if (!ocupado) begin
                if (cargar) begin
                    sh      <= {1'b1, dato, 1'b0};
                    n       <= 4'd0;
                    ocupado <= 1'b1;
                end
            end else if (tick) begin
                tx_o <= sh[0];
                sh   <= {1'b1, sh[9:1]};
                n    <= n + 4'd1;
                if (n == 4'd9) ocupado <= 1'b0;   // ya sale el bit de parada
            end
        end
    end
endmodule
