// Generado por herramientas/generar_tablas.py. NO EDITAR A MANO.
// Comandos del interprete UART: codigo interno, hash de 24 bits y longitud.
// Hash: h = rotl5(h) ^ c (24 bits), h0 = 0, c en mayusculas.
localparam [4:0] CMD_NINGUNO = 5'd0;
localparam [4:0]  CMD_IDN = 5'd1;   // *IDN?
localparam [23:0] CMD_IDN_H = 24'h8599FD;
localparam [5:0]  CMD_IDN_L = 6'd5;
localparam [4:0]  CMD_RST = 5'd2;   // *RST
localparam [23:0] CMD_RST_H = 24'h144234;
localparam [5:0]  CMD_RST_L = 6'd4;
localparam [4:0]  CMD_HELP = 5'd3;   // HELP?
localparam [23:0] CMD_HELP_H = 24'hA3BA3B;
localparam [5:0]  CMD_HELP_L = 6'd5;
localparam [4:0]  CMD_STAT = 5'd4;   // STAT?
localparam [23:0] CMD_STAT_H = 24'h1B0EBA;
localparam [5:0]  CMD_STAT_L = 6'd5;
localparam [4:0]  CMD_START = 5'd5;   // START
localparam [23:0] CMD_START_H = 24'h1B0E11;
localparam [5:0]  CMD_START_L = 6'd5;
localparam [4:0]  CMD_STOP = 5'd6;   // STOP
localparam [23:0] CMD_STOP_H = 24'h28D9B0;
localparam [5:0]  CMD_STOP_L = 6'd4;
localparam [4:0]  CMD_CLR = 5'd7;   // CLR
localparam [23:0] CMD_CLR_H = 24'h0105D2;
localparam [5:0]  CMD_CLR_L = 6'd3;
localparam [4:0]  CMD_GATE = 5'd8;   // GATE
localparam [23:0] CMD_GATE_H = 24'h228EC5;
localparam [5:0]  CMD_GATE_L = 6'd4;
localparam [4:0]  CMD_GATE_DEL = 5'd9;   // GATE:DEL
localparam [23:0] CMD_GATE_DEL_H = 24'h4E3000;
localparam [5:0]  CMD_GATE_DEL_L = 6'd8;
localparam [4:0]  CMD_GATE_WARN = 5'd10;   // GATE:WARN
localparam [23:0] CMD_GATE_WARN_H = 24'hCF9387;
localparam [5:0]  CMD_GATE_WARN_L = 6'd9;
localparam [4:0]  CMD_GATE_MAN = 5'd11;   // GATE:MAN
localparam [23:0] CMD_GATE_MAN_H = 24'h4E1482;
localparam [5:0]  CMD_GATE_MAN_L = 6'd8;
localparam [4:0]  CMD_COUNT = 5'd12;   // COUNT?
localparam [23:0] CMD_COUNT_H = 24'hDBB23D;
localparam [5:0]  CMD_COUNT_L = 6'd6;
localparam [4:0]  CMD_FINAL = 5'd13;   // FINAL?
localparam [23:0] CMD_FINAL_H = 24'hB60D37;
localparam [5:0]  CMD_FINAL_L = 6'd6;
localparam [4:0]  CMD_FREQ = 5'd14;   // FREQ?
localparam [23:0] CMD_FREQ_H = 24'h481E1B;
localparam [5:0]  CMD_FREQ_L = 6'd5;
localparam [4:0]  CMD_FREQ_GATE = 5'd15;   // FREQ:GATE
localparam [23:0] CMD_FREQ_GATE_H = 24'hC60F24;
localparam [5:0]  CMD_FREQ_GATE_L = 6'd9;
localparam [4:0]  CMD_CH_EDGE = 5'd16;   // CH:EDGE
localparam [23:0] CMD_CH_EDGE_H = 24'h8388F6;
localparam [5:0]  CMD_CH_EDGE_L = 6'd7;
localparam [4:0]  CMD_CH_SRC = 5'd17;   // CH:SRC
localparam [23:0] CMD_CH_SRC_H = 24'h9C4681;
localparam [5:0]  CMD_CH_SRC_L = 6'd6;
localparam [4:0]  CMD_CH_FILT = 5'd18;   // CH:FILT
localparam [23:0] CMD_CH_FILT_H = 24'h823D87;
localparam [5:0]  CMD_CH_FILT_L = 6'd7;
localparam [4:0]  CMD_CH_Q = 5'd19;   // CH?
localparam [23:0] CMD_CH_Q_H = 24'h01053F;
localparam [5:0]  CMD_CH_Q_L = 6'd3;
localparam [4:0]  CMD_ALM = 5'd20;   // ALM?
localparam [23:0] CMD_ALM_H = 24'h21B99F;
localparam [5:0]  CMD_ALM_L = 6'd4;
localparam [4:0]  CMD_ALM_CLR = 5'd21;   // ALM:CLR
localparam [23:0] CMD_ALM_CLR_H = 24'hCC150E;
localparam [5:0]  CMD_ALM_CLR_L = 6'd7;

// Decodifica (longitud, hash) -> codigo interno (0 = desconocido)
function [4:0] f_cmd_codigo;
    input [5:0]  lon;
    input [23:0] h;
    begin
        case ({lon, h})
            {6'd5, 24'h8599FD}: f_cmd_codigo = 5'd1;   // *IDN?
            {6'd4, 24'h144234}: f_cmd_codigo = 5'd2;   // *RST
            {6'd5, 24'hA3BA3B}: f_cmd_codigo = 5'd3;   // HELP?
            {6'd5, 24'h1B0EBA}: f_cmd_codigo = 5'd4;   // STAT?
            {6'd5, 24'h1B0E11}: f_cmd_codigo = 5'd5;   // START
            {6'd4, 24'h28D9B0}: f_cmd_codigo = 5'd6;   // STOP
            {6'd3, 24'h0105D2}: f_cmd_codigo = 5'd7;   // CLR
            {6'd4, 24'h228EC5}: f_cmd_codigo = 5'd8;   // GATE
            {6'd8, 24'h4E3000}: f_cmd_codigo = 5'd9;   // GATE:DEL
            {6'd9, 24'hCF9387}: f_cmd_codigo = 5'd10;   // GATE:WARN
            {6'd8, 24'h4E1482}: f_cmd_codigo = 5'd11;   // GATE:MAN
            {6'd6, 24'hDBB23D}: f_cmd_codigo = 5'd12;   // COUNT?
            {6'd6, 24'hB60D37}: f_cmd_codigo = 5'd13;   // FINAL?
            {6'd5, 24'h481E1B}: f_cmd_codigo = 5'd14;   // FREQ?
            {6'd9, 24'hC60F24}: f_cmd_codigo = 5'd15;   // FREQ:GATE
            {6'd7, 24'h8388F6}: f_cmd_codigo = 5'd16;   // CH:EDGE
            {6'd6, 24'h9C4681}: f_cmd_codigo = 5'd17;   // CH:SRC
            {6'd7, 24'h823D87}: f_cmd_codigo = 5'd18;   // CH:FILT
            {6'd3, 24'h01053F}: f_cmd_codigo = 5'd19;   // CH?
            {6'd4, 24'h21B99F}: f_cmd_codigo = 5'd20;   // ALM?
            {6'd7, 24'hCC150E}: f_cmd_codigo = 5'd21;   // ALM:CLR
            default: f_cmd_codigo = 5'd0;
        endcase
    end
endfunction

// Indice de la tabla de comandos (pliegue 'xor3' del hash, sin colisiones)
function [7:0] f_cmd_indice;
    input [23:0] h;
    f_cmd_indice = h[7:0] ^ h[15:8] ^ h[23:16];
endfunction
