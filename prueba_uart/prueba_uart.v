// Sonda UART de la placa IBMETRO. Transmite cada 100 ms por TX_PIN, a 115200 8N1:
//   "A=x B=y N=hh\r\n"  x = nivel del pin de entrada A, y = nivel del pin 31 (RX ESP32),
//   hh = cantidad de flancos de bajada vistos en A (hex, modulo 256).
// Sirve para saber cual pin es TX hacia el FT232 y si las lineas RX estan en reposo en 1.
module prueba_uart (
    input  wire clk50_i,
    input  wire pin_a_i,      // entrada probable de RX de la PC
    input  wire rx_esp_i,     // pin 31
    output reg  tx_o = 1'b1
);
    localparam integer DIV = 434;            // 50e6 / 115200
    reg [2:0] sa = 3'b111, sb = 3'b111;
    reg [7:0] nflancos = 8'd0;
    always @(posedge clk50_i) begin
        sa <= {sa[1:0], pin_a_i};
        sb <= {sb[1:0], rx_esp_i};
        if (sa[2] & ~sa[1]) nflancos <= nflancos + 8'd1;
    end

    function [7:0] hexc; input [3:0] v;
        hexc = (v < 4'd10) ? (8'h30 + v) : (8'h37 + v);
    endfunction

    reg [3:0]  idx = 4'd0;
    reg [7:0]  ch;
    always @* begin
        case (idx)
            4'd0:  ch = "A";  4'd1:  ch = "=";  4'd2:  ch = sa[2] ? "1" : "0";
            4'd3:  ch = " ";  4'd4:  ch = "B";  4'd5:  ch = "=";
            4'd6:  ch = sb[2] ? "1" : "0";      4'd7:  ch = " ";
            4'd8:  ch = "N";  4'd9:  ch = "=";
            4'd10: ch = hexc(nflancos[7:4]);    4'd11: ch = hexc(nflancos[3:0]);
            4'd12: ch = 8'h0D;                  default: ch = 8'h0A;
        endcase
    end

    reg [8:0]  bdiv = 9'd0;
    reg [3:0]  bit_n = 4'd0;      // 0 = libre; 1..10 = start, 8 datos, stop
    reg [9:0]  sh = 10'h3FF;
    reg [22:0] pausa = 23'd0;
    always @(posedge clk50_i) begin
        if (bit_n == 4'd0) begin
            tx_o <= 1'b1;
            if (idx != 4'd0 || pausa == 23'd4_999_999) begin
                pausa <= 23'd0;
                sh    <= {1'b1, ch, 1'b0};
                bit_n <= 4'd1;
                bdiv  <= 9'd0;
            end else
                pausa <= pausa + 23'd1;
        end else if (bdiv == DIV - 1) begin
            bdiv <= 9'd0;
            if (bit_n == 4'd10) begin
                bit_n <= 4'd0;
                idx   <= (idx == 4'd13) ? 4'd0 : idx + 4'd1;
            end else
                bit_n <= bit_n + 4'd1;
        end else
            bdiv <= bdiv + 9'd1;
        if (bit_n != 4'd0) tx_o <= sh[bit_n - 1];
    end
endmodule
