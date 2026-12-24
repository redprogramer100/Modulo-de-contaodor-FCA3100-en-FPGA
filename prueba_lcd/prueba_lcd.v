// Prueba del LCD 1602 con modulo I2C (PCF8574) en la placa IBMETRO (EP2C5T144C8).
// SDA = pin 44, SCL = pin 47, colector abierto (pull-up de 10 kOhm a 3.3 V y 2N7002 a 5 V en la placa).
// 1. Busca la direccion del PCF8574 (0x20..0x27 y 0x38..0x3F) con una escritura de prueba.
// 2. Inicializa el HD44780 en 4 bits. Mapeo del PCF8574: P0=RS P1=RW P2=EN P3=luz P4..P7=D4..D7.
// 3. Linea 1: "IBMETRO I2C:0xNN" (direccion encontrada). Linea 2: "Seg: NNNN" (segundos).
// LED: CONTANDO = direccion encontrada; ERROR = ninguna responde o un NACK; SIN CONTAR = latido 1 Hz.
module prueba_lcd (
    input  wire clk50_i,
    inout  wire lcd_sda_io,
    inout  wire lcd_scl_io,
    output wire led_contando_n,
    output wire led_error_n,
    output wire led_sin_contar_n
);
    // ------------------------------------------------------------ I2C
    reg        go = 1'b0;
    reg  [6:0] addr_tx = 7'h20;
    reg  [7:0] dato_tx = 8'h00;
    wire       busy, nack;
    wire       scl_low, sda_low;
    reg  [1:0] sda_s = 2'b11;
    always @(posedge clk50_i) sda_s <= {sda_s[0], lcd_sda_io};

    i2c_wr u_i2c (.clk(clk50_i), .go(go), .addr(addr_tx), .dato(dato_tx),
                  .sda_in(sda_s[1]), .busy(busy), .nack(nack),
                  .scl_low(scl_low), .sda_low(sda_low));
    assign lcd_scl_io = scl_low ? 1'b0 : 1'bz;
    assign lcd_sda_io = sda_low ? 1'b0 : 1'bz;

    // ------------------------------------------------------------ tiempo
    reg [15:0] div_ms = 16'd0;
    wire tick_ms = (div_ms == 16'd49_999);
    always @(posedge clk50_i) div_ms <= tick_ms ? 16'd0 : div_ms + 16'd1;

    reg [9:0]  ms_seg = 10'd0;
    reg [15:0] seg_bcd = 16'h0000;
    reg        latido = 1'b0;
    always @(posedge clk50_i) if (tick_ms) begin
        if (ms_seg == 10'd999) begin
            ms_seg <= 10'd0;
            latido <= ~latido;
            if (seg_bcd[3:0] != 4'd9) seg_bcd[3:0] <= seg_bcd[3:0] + 4'd1;
            else begin
                seg_bcd[3:0] <= 4'd0;
                if (seg_bcd[7:4] != 4'd9) seg_bcd[7:4] <= seg_bcd[7:4] + 4'd1;
                else begin
                    seg_bcd[7:4] <= 4'd0;
                    if (seg_bcd[11:8] != 4'd9) seg_bcd[11:8] <= seg_bcd[11:8] + 4'd1;
                    else begin
                        seg_bcd[11:8] <= 4'd0;
                        seg_bcd[15:12] <= (seg_bcd[15:12] == 4'd9) ? 4'd0 : seg_bcd[15:12] + 4'd1;
                    end
                end
            end
        end else
            ms_seg <= ms_seg + 10'd1;
    end

    // ------------------------------------------------------------ programa
    // Entrada de 14 bits: [13:12] tipo, [11:0] valor.
    //   0 = comando LCD, 1 = caracter (valor[8]=1: especial), 2 = medio byte de inicio,
    //   3 = espera de valor ms (valor 0 = saltar a LAZO).
    localparam [5:0] LAZO = 6'd31;
    function [13:0] rom;
        input [5:0] pc;
        case (pc)
            6'd0:  rom = {2'd3, 12'd50};
            6'd1:  rom = {2'd2, 12'h003};  6'd2:  rom = {2'd3, 12'd5};
            6'd3:  rom = {2'd2, 12'h003};  6'd4:  rom = {2'd3, 12'd1};
            6'd5:  rom = {2'd2, 12'h003};  6'd6:  rom = {2'd3, 12'd1};
            6'd7:  rom = {2'd2, 12'h002};  6'd8:  rom = {2'd3, 12'd1};
            6'd9:  rom = {2'd0, 12'h028};  6'd10: rom = {2'd0, 12'h00C};
            6'd11: rom = {2'd0, 12'h006};  6'd12: rom = {2'd0, 12'h001};
            6'd13: rom = {2'd3, 12'd3};
            6'd14: rom = {2'd0, 12'h080};
            6'd15: rom = {2'd1, 4'h0, "I"}; 6'd16: rom = {2'd1, 4'h0, "B"};
            6'd17: rom = {2'd1, 4'h0, "M"}; 6'd18: rom = {2'd1, 4'h0, "E"};
            6'd19: rom = {2'd1, 4'h0, "T"}; 6'd20: rom = {2'd1, 4'h0, "R"};
            6'd21: rom = {2'd1, 4'h0, "O"}; 6'd22: rom = {2'd1, 4'h0, " "};
            6'd23: rom = {2'd1, 4'h0, "I"}; 6'd24: rom = {2'd1, 4'h0, "2"};
            6'd25: rom = {2'd1, 4'h0, "C"}; 6'd26: rom = {2'd1, 4'h0, ":"};
            6'd27: rom = {2'd1, 4'h0, "0"}; 6'd28: rom = {2'd1, 4'h0, "x"};
            6'd29: rom = {2'd1, 12'h190};   6'd30: rom = {2'd1, 12'h191};
            6'd31: rom = {2'd0, 12'h0C0};
            6'd32: rom = {2'd1, 4'h0, "S"}; 6'd33: rom = {2'd1, 4'h0, "e"};
            6'd34: rom = {2'd1, 4'h0, "g"}; 6'd35: rom = {2'd1, 4'h0, ":"};
            6'd36: rom = {2'd1, 4'h0, " "};
            6'd37: rom = {2'd1, 12'h183};   6'd38: rom = {2'd1, 12'h182};
            6'd39: rom = {2'd1, 12'h181};   6'd40: rom = {2'd1, 12'h180};
            6'd48: rom = {2'd3, 12'd200};
            6'd49: rom = {2'd3, 12'd0};
            default: rom = {2'd1, 4'h0, " "};   // 41..47: espacios
        endcase
    endfunction

    function [7:0] hexc; input [3:0] v;
        hexc = (v < 4'd10) ? (8'h30 + v) : (8'h37 + v);
    endfunction

    reg  [6:0] addr_lcd = 7'h27;
    reg  [5:0] pc = 6'd0;
    wire [13:0] ins = rom(pc);
    wire [1:0]  tipo = ins[13:12];
    wire [11:0] val  = ins[11:0];
    reg  [7:0]  car;
    always @* begin
        if (!val[8])            car = val[7:0];
        else case (val[7:0])
            8'h83:   car = 8'h30 + seg_bcd[15:12];
            8'h82:   car = 8'h30 + seg_bcd[11:8];
            8'h81:   car = 8'h30 + seg_bcd[7:4];
            8'h80:   car = 8'h30 + seg_bcd[3:0];
            8'h90:   car = hexc({1'b0, addr_lcd[6:4]});
            default: car = hexc(addr_lcd[3:0]);
        endcase
    end
    wire [7:0] byte_lcd = (tipo == 2'd2) ? {val[3:0], 4'h0} : (tipo == 2'd1) ? car : val[7:0];
    wire       rs       = (tipo == 2'd1);

    localparam S_SONDA = 3'd0, S_SIG = 3'd1, S_NIB = 3'd2, S_ESP1 = 3'd3,
               S_ESPI2C = 3'd4, S_PAUSA = 3'd5, S_FALLA = 3'd6;
    reg [2:0]  st = S_PAUSA;
    reg        sondeando = 1'b1;
    reg [3:0]  cand = 4'd0;
    reg [1:0]  k = 2'd0;
    reg [11:0] espera = 12'd100;       // 100 ms al encender
    reg        hallado = 1'b0, error = 1'b0;

    wire [6:0] addr_cand = cand[3] ? (7'h38 + cand[2:0]) : (7'h20 + cand[2:0]);
    wire [3:0] nib = k[1] ? byte_lcd[3:0] : byte_lcd[7:4];

    always @(posedge clk50_i) begin
        go <= 1'b0;
        case (st)
        S_SONDA: begin                         // escritura de prueba en addr_cand
            addr_tx <= addr_cand; dato_tx <= 8'h08; go <= 1'b1; st <= S_ESP1;
        end
        S_SIG: begin                           // ejecutar la entrada pc
            if (tipo == 2'd3) begin
                if (val == 12'd0) pc <= LAZO;
                else begin espera <= val; st <= S_PAUSA; end
            end else begin
                k <= 2'd0; st <= S_NIB;
            end
        end
        S_NIB: begin                           // un medio byte = 2 escrituras (EN=1, EN=0)
            addr_tx <= addr_lcd;
            dato_tx <= {nib, 1'b1, ~k[0], 1'b0, rs};
            go <= 1'b1; st <= S_ESP1;
        end
        S_ESP1: st <= S_ESPI2C;                // busy sube un ciclo despues de go
        S_ESPI2C: if (!busy) begin
            if (sondeando) begin
                if (!nack) begin
                    addr_lcd <= addr_cand; hallado <= 1'b1; sondeando <= 1'b0;
                    pc <= 6'd0; st <= S_SIG;
                end else if (cand == 4'd15) begin
                    cand <= 4'd0; error <= 1'b1; espera <= 12'd500; st <= S_PAUSA;
                end else begin
                    cand <= cand + 4'd1; st <= S_SONDA;
                end
            end else begin
                if (nack) error <= 1'b1;
                if ((tipo == 2'd2 && k == 2'd1) || k == 2'd3) begin
                    pc <= pc + 6'd1; st <= S_SIG;
                end else begin
                    k <= k + 2'd1; st <= S_NIB;
                end
            end
        end
        S_PAUSA: if (tick_ms) begin
            if (espera <= 12'd1) begin
                if (sondeando) st <= S_SONDA;
                else begin pc <= pc + 6'd1; st <= S_SIG; end
            end else
                espera <= espera - 12'd1;
        end
        default: st <= S_PAUSA;
        endcase
    end

    assign led_contando_n   = ~hallado;
    assign led_error_n      = ~error;
    assign led_sin_contar_n = ~latido;
endmodule

// Escritura I2C de un byte: START, direccion+W, ACK, dato, ACK, STOP. SCL = 100 kHz (50 MHz / 500).
module i2c_wr (
    input  wire       clk,
    input  wire       go,
    input  wire [6:0] addr,
    input  wire [7:0] dato,
    input  wire       sda_in,
    output wire       busy,
    output reg        nack = 1'b0,
    output reg        scl_low = 1'b0,
    output reg        sda_low = 1'b0
);
    reg [6:0]  tdiv = 7'd0;
    wire       tick = (tdiv == 7'd124);
    reg [1:0]  st = 2'd0, ph = 2'd0;
    reg [4:0]  idx = 5'd0;
    reg [17:0] sh = 18'h3FFFF;
    assign busy = (st != 2'd0);

    always @(posedge clk) begin
        tdiv <= tick ? 7'd0 : tdiv + 7'd1;
        if (st == 2'd0) begin
            scl_low <= 1'b0; sda_low <= 1'b0;
            if (go) begin
                st <= 2'd1; ph <= 2'd0; idx <= 5'd0; nack <= 1'b0;
                sh <= {addr, 1'b0, 1'b1, dato, 1'b1};
            end
        end else if (tick) begin
            ph <= ph + 2'd1;
            case (st)
            2'd1: begin                                    // START
                if (ph == 2'd0) sda_low <= 1'b1;
                if (ph == 2'd1) begin scl_low <= 1'b1; st <= 2'd2; ph <= 2'd0; end
            end
            2'd2: case (ph)                                // 18 bits (con los 2 ACK)
                2'd0: sda_low <= ~sh[17];
                2'd1: scl_low <= 1'b0;
                2'd2: if ((idx == 5'd8 || idx == 5'd17) && sda_in) nack <= 1'b1;
                2'd3: begin
                    scl_low <= 1'b1;
                    sh <= {sh[16:0], 1'b1};
                    if (idx == 5'd17) st <= 2'd3; else idx <= idx + 5'd1;
                end
            endcase
            2'd3: case (ph)                                // STOP
                2'd0: sda_low <= 1'b1;
                2'd1: scl_low <= 1'b0;
                2'd2: sda_low <= 1'b0;
                2'd3: st <= 2'd0;
            endcase
            endcase
        end
    end
endmodule
