// mul_div_seq: unidad aritmetica serie del interprete (version de area minima).
// Registro de trabajo X (XW = 69 bits por defecto), divisor D (32 bits) y resto R (33 bits).
// Una orden (inicio) ejecuta:
//   1) n_mul veces X <= X*10: cada vez X da una vuelta completa por la derecha (XW ciclos)
//      y un sumador de 1 bit calcula X*8 + X*2 con los bits que ya salieron.
//   2) si dividir: X <= redondeo(X / D): division restauradora, 1 bit por ciclo con un solo
//      restador de 33 bits (XW ciclos), y una vuelta mas (XW ciclos) que suma el bit de
//      redondeo (2*resto >= D). Es lo mismo que floor((X + floor(D/2)) / D).
// Asi Q = (A*10^n + D/2) / D, que cubre T en ns (t*10 con CLK_HZ = 100 MHz) y la
// frecuencia en mHz (N*10^11 / M).
// No hay sumadores anchos: X solo se carga, se desplaza a la izquierda o rota a la derecha.
// Carga: cargar_x pone X <= x_in; cargar_d pone D <= d_in (solo en reposo).
// Lectura serie: con desplazar, X <= X << 1; bit_o = X[63] (MSB de los 64 bits bajos),
// para alimentar bin2bcd_seq sin bus paralelo.
// dividir con D = 0: err = 1 y listo al ciclo siguiente (X no cambia).
// Latencia: 1 + XW*n_mul (+ 2*XW + 1 si divide) ciclos de inicio a listo (N*10^11/M: 898).
module mul_div_seq #(
    parameter XW = 69
) (
    input             clk,
    input             rst,
    input             cargar_x,
    input      [47:0] x_in,
    input             cargar_d,
    input      [31:0] d_in,
    input             inicio,
    input      [3:0]  n_mul,
    input             dividir,
    input             desplazar,
    output            bit_o,
    output     [31:0] d_o,
    output reg        listo,
    output            ocupado,
    output reg        err
);
    localparam [1:0] F_LIBRE = 2'd0, F_MUL = 2'd1, F_DIV = 2'd2, F_RND = 2'd3;
    localparam [6:0] XW7 = XW;

    reg [1:0]    fase;
    reg [XW-1:0] x;
    reg [31:0]   d;
    reg [32:0]   r;
    reg [6:0]    n;       // bits que faltan de la vuelta o de la division
    reg [3:0]    nm;      // multiplicaciones por 10 que faltan
    reg [2:0]    hs;      // ultimos 3 bits que salieron (x[i-1], x[i-2], x[i-3])
    reg          c;       // acarreo serie
    reg          div_r;

    assign bit_o   = x[63];
    assign d_o     = d;
    assign ocupado = (fase != F_LIBRE);

    // division: un restador compara y resta
    wire [32:0] rs   = {r[31:0], x[XW-1] & (fase == F_DIV)};   // en F_RND entra 0: 2*resto
    wire [33:0] dif  = {1'b0, rs} - {2'b00, d};
    wire        cabe = ~dif[33];

    // suma serie: F_MUL: x[i-1] + x[i-3] + c (X*2 + X*8); F_RND: x[i] + c (c inicial = redondeo)
    // F_RND: un ciclo previo (n = XW+1) guarda el bit de redondeo en rbit; asi el restador
    // no queda en serie con el sumador de 1 bit.
    reg         rbit;
    wire        prim = (n == XW7);
    wire        prev = (n == XW7 + 7'd1);
    wire        cin  = (fase == F_RND && prim) ? rbit : c;
    wire [1:0]  s2   = (fase == F_MUL) ? ({1'b0, hs[0]} + {1'b0, hs[2]} + {1'b0, cin})
                                       : ({1'b0, x[0]} + {1'b0, cin});

    // X: cargar / desplazar a la izquierda / rotar a la derecha
    wire x_carga = (fase == F_LIBRE) & cargar_x;
    wire x_izq   = ((fase == F_LIBRE) & desplazar) | (fase == F_DIV);
    wire x_der   = (fase == F_MUL) | ((fase == F_RND) & ~prev);
    always @(posedge clk) begin
        if (rst)          x <= {XW{1'b0}};
        else if (x_carga) x <= {{(XW-48){1'b0}}, x_in};
        else if (x_izq)   x <= {x[XW-2:0], cabe & (fase == F_DIV)};
        else if (x_der)   x <= {s2[0], x[XW-1:1]};
    end

    always @(posedge clk) begin
        listo <= 1'b0;
        if (rst) begin
            fase  <= F_LIBRE;
            d     <= 32'd0;
            r     <= 33'd0;
            n     <= 7'd0;
            nm    <= 4'd0;
            hs    <= 3'd0;
            c     <= 1'b0;
            div_r <= 1'b0;
            err   <= 1'b0;
            rbit  <= 1'b0;
        end else begin
            case (fase)
                F_LIBRE: begin
                    if (cargar_d) d <= d_in;
                    r  <= 33'd0;
                    hs <= 3'd0;
                    c  <= 1'b0;
                    n  <= XW7;
                    nm <= n_mul;
                    if (inicio) begin
                        div_r <= dividir;
                        err   <= dividir && (d == 32'd0);
                        if (dividir && d == 32'd0)  listo <= 1'b1;
                        else if (n_mul != 4'd0)     fase  <= F_MUL;
                        else if (dividir)           fase  <= F_DIV;
                        else                        listo <= 1'b1;
                    end
                end
                F_MUL: begin
                    hs <= {hs[1:0], x[0]};
                    c  <= s2[1];
                    n  <= n - 7'd1;
                    if (n == 7'd1) begin            // fin de la vuelta: X = X*10
                        n  <= XW7;
                        hs <= 3'd0;
                        c  <= 1'b0;
                        nm <= nm - 4'd1;
                        if (nm == 4'd1) begin
                            if (div_r) fase <= F_DIV;
                            else begin
                                listo <= 1'b1;
                                fase  <= F_LIBRE;
                            end
                        end
                    end
                end
                F_DIV: begin
                    r <= cabe ? dif[32:0] : rs;
                    n <= n - 7'd1;
                    if (n == 7'd1) begin
                        n    <= XW7 + 7'd1;
                        c    <= 1'b0;
                        fase <= F_RND;
                    end
                end
                default: begin   // F_RND: X <= X + (2*resto >= D)
                    if (prev) rbit <= cabe;
                    else      c    <= s2[1];
                    n <= n - 7'd1;
                    if (n == 7'd1) begin
                        listo <= 1'b1;
                        fase  <= F_LIBRE;
                    end
                end
            endcase
        end
    end
endmodule
