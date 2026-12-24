// bin2bcd_seq: binario de 64 bits a ND digitos BCD, double dabble serie por digito.
// - Los ND digitos estan en un anillo de desplazamiento (ND*4 flip-flops). Por cada bit de
//   entrada el anillo da una vuelta de ND ciclos: el digito que sale por abajo se ajusta
//   (+3 si >= 5), se desplaza 1 bit con el acarreo del digito anterior y entra por arriba.
//   Solo hay un ajustador de 4 bits: el area es casi solo los flip-flops.
// - inicio (pulso): borra y empieza. Toma 64 bits de bit_i, MSB primero; toma = 1 en el
//   ciclo en que lee cada bit (la fuente desplaza su registro con toma).
// - listo: pulso al terminar; los digitos quedan estables hasta el siguiente inicio.
// - digito = digito idx (0 = unidades, ND-1 = el mas significativo; idx >= ND da 0),
//   registrado: llega 1 ciclo despues de poner idx.
// ND = 16 por defecto: vale para numeros < 10^16. Los del protocolo lo cumplen
// (T en ns < 2^48*10 = 2.8e15, conteos < 2^40, N y M < 2^32, f en mHz <= 1e11).
// Latencia: 64*ND + 1 ciclos de inicio a listo (1025 con ND = 16).
module bin2bcd_seq #(
    parameter ND = 16
) (
    input            clk,
    input            rst,
    input            inicio,
    input            bit_i,
    output           toma,
    output reg       listo,
    input      [4:0] idx,
    output reg [3:0] digito
);
    reg [ND*4-1:0] anillo;
    reg [4:0]      nd;       // digito dentro de la vuelta
    reg [6:0]      nb;       // bits que faltan
    reg            act, c;

    function [3:0] mas3;
        input [3:0] x;
        case (x)
            4'd5:    mas3 = 4'd8;
            4'd6:    mas3 = 4'd9;
            4'd7:    mas3 = 4'd10;
            4'd8:    mas3 = 4'd11;
            4'd9:    mas3 = 4'd12;
            default: mas3 = x;
        endcase
    endfunction

    wire       primero = (nd == 5'd0);
    wire [3:0] aj      = mas3(anillo[3:0]);
    wire       cin     = primero ? bit_i : c;
    assign toma = act & primero;

    always @(posedge clk) begin
        listo <= 1'b0;
        if (rst || inicio) anillo <= {ND*4{1'b0}};
        else if (act)      anillo <= {aj[2:0], cin, anillo[ND*4-1:4]};
        if (rst) begin
            act <= 1'b0;
            nd  <= 5'd0;
            nb  <= 7'd0;
            c   <= 1'b0;
        end else if (inicio) begin
            act <= 1'b1;
            nd  <= 5'd0;
            nb  <= 7'd64;
            c   <= 1'b0;
        end else if (act) begin
            c <= aj[3];
            if (nd == ND - 1) begin
                nd <= 5'd0;
                nb <= nb - 7'd1;
                if (nb == 7'd1) begin
                    act   <= 1'b0;
                    listo <= 1'b1;
                end
            end else
                nd <= nd + 5'd1;
        end
    end

    // digito por indice (los indices >= ND dan 0)
    wire [79:0] be = {{(80-ND*4){1'b0}}, anillo};
    always @(posedge clk) begin
        case (idx)
            5'd0:  digito <= be[3:0];    5'd1:  digito <= be[7:4];
            5'd2:  digito <= be[11:8];   5'd3:  digito <= be[15:12];
            5'd4:  digito <= be[19:16];  5'd5:  digito <= be[23:20];
            5'd6:  digito <= be[27:24];  5'd7:  digito <= be[31:28];
            5'd8:  digito <= be[35:32];  5'd9:  digito <= be[39:36];
            5'd10: digito <= be[43:40];  5'd11: digito <= be[47:44];
            5'd12: digito <= be[51:48];  5'd13: digito <= be[55:52];
            5'd14: digito <= be[59:56];  5'd15: digito <= be[63:60];
            5'd16: digito <= be[67:64];  5'd17: digito <= be[71:68];
            5'd18: digito <= be[75:72];  5'd19: digito <= be[79:76];
            default: digito <= 4'd0;
        endcase
    end
endmodule
