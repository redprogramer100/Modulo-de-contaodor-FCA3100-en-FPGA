// fifo_tx: FIFO de 2^AW bytes (512 por defecto) en un bloque M4K.
// - Escritura: wr con llena = 0. Lectura: rd con vacia = 0; dout es valido en el ciclo
//   siguiente a rd (lectura sincrona, como la M4K).
// - Se usa para la salida (TX) y para la entrada (RX) del interprete.
// Latencia: escritura -> vacia = 0 en 1 ciclo; rd -> dout en 1 ciclo.
module fifo_tx #(
    parameter AW = 9
) (
    input             clk,
    input             rst,
    input             wr,
    input      [7:0]  din,
    input             rd,
    output reg [7:0]  dout,
    output            vacia,
    output            llena,
    output reg [AW:0] cuenta
);
    (* ramstyle = "M4K" *) reg [7:0] mem [0:(1<<AW)-1];
    reg [AW-1:0] pw, pr;

    wire hace_wr = wr & ~llena;
    wire hace_rd = rd & ~vacia;
    assign vacia = (cuenta == {(AW+1){1'b0}});
    assign llena = cuenta[AW];

    always @(posedge clk) begin
        if (hace_wr) mem[pw] <= din;
        dout <= mem[pr];
    end

    always @(posedge clk) begin
        if (rst) begin
            pw     <= {AW{1'b0}};
            pr     <= {AW{1'b0}};
            cuenta <= {(AW+1){1'b0}};
        end else begin
            if (hace_wr) pw <= pw + 1'b1;
            if (hace_rd) pr <= pr + 1'b1;
            case ({hace_wr, hace_rd})
                2'b10:   cuenta <= cuenta + 1'b1;
                2'b01:   cuenta <= cuenta - 1'b1;
                default: cuenta <= cuenta;
            endcase
        end
    end
endmodule
