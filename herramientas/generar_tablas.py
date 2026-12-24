# -*- coding: utf-8 -*-
"""Genera las tablas del interprete UART del contador IBMETRO.

Salidas (no editar a mano):
  rtl/gen/comandos.vh  codigos internos, hash de 24 bits y longitud de cada comando,
                       y la funcion f_cmd_codigo(longitud, hash) que los decodifica.
  rtl/gen/textos.vh    direccion y longitud de cada texto: TXT_<NOMBRE> = {dir[8:0], lon[7:0]}
                       y TXT_TAM (bytes de la ROM).
  rtl/gen/textos.hex   la ROM de textos, un byte por linea, para $readmemh.
  rtl/gen/comandos.hex tabla de comandos para una M4K (256 x 35 bits), indexada por
                       f_cmd_indice(hash) (8 bits); cada entrada es {codigo[4:0], longitud[5:0],
                       hash[23:0]} y el interprete compara la longitud y el hash completos.
  rtl/gen/micro.hex    microprograma de las respuestas (128 x 36 bits, una M4K).
  rtl/gen/micro.vh     codigos de campos del microprograma y direccion de inicio de cada
                       respuesta (UP_<NOMBRE>).

Hash: h = rotl5(h) ^ c en 24 bits, h0 = 0, c en mayusculas. La clave del comando es
(longitud, hash). El script para con error si dos comandos tienen la misma clave.

Uso:  python -I herramientas/generar_tablas.py
"""
import os
import sys

# (texto del comando, nombre interno). El codigo interno es la posicion + 1 (0 = desconocido).
COMANDOS = [
    ("*IDN?", "IDN"),
    ("*RST", "RST"),
    ("HELP?", "HELP"),
    ("STAT?", "STAT"),
    ("START", "START"),
    ("STOP", "STOP"),
    ("CLR", "CLR"),
    ("GATE", "GATE"),
    ("GATE:DEL", "GATE_DEL"),
    ("GATE:WARN", "GATE_WARN"),
    ("GATE:MAN", "GATE_MAN"),
    ("COUNT?", "COUNT"),
    ("FINAL?", "FINAL"),
    ("FREQ?", "FREQ"),
    ("FREQ:GATE", "FREQ_GATE"),
    ("CH:EDGE", "CH_EDGE"),
    ("CH:SRC", "CH_SRC"),
    ("CH:FILT", "CH_FILT"),
    ("CH?", "CH_Q"),
    ("ALM?", "ALM"),
    ("ALM:CLR", "ALM_CLR"),
]

# (nombre, texto). Los textos se guardan sin fin de linea, salvo CRLF.
TEXTOS = [
    ("IDN", "IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0"),
    ("HELP", " ".join(c for c, _ in COMANDOS)),
    ("CRLF", "\r\n"),
    ("OK", "OK"),
    ("ERR", "ERR "),
    ("STAT", "STAT EST="),
    ("IDLE", "IDLE"),
    ("ARM", "ARM"),
    ("CONT", "CONT"),
    ("FIN", "FIN"),
    ("MODO_EQ", " MODO="),
    ("AUTO", "AUTO"),
    ("MAN", "MAN"),
    ("CH_EQ", " CH="),
    ("T_EQ", " T="),
    ("REST_EQ", " REST="),
    ("ALM_EQ", " ALM="),
    ("CNT_T", "CNT T="),
    ("FIN_T", "FIN T="),
    ("C", " C"),
    ("ALM_SP", "ALM "),
    ("WARN", "WARN REST="),
    ("MODO_SP", "MODO "),
    ("FRQ", "FRQ"),
    ("NAN", "NAN"),
    ("N_EQ", " N="),
    ("M_EQ", " M="),
    ("CH", "CH"),
    ("SRC_EQ", " SRC="),
    ("EDGE_EQ", " EDGE="),
    ("FILT_EQ", " FILT="),
]

HASH_W = 24
TABLA_N = 256        # entradas de la tabla de comandos (indice de 8 bits)
MASCARA = (1 << HASH_W) - 1
ROM_MAX = 512        # direccion de 9 bits
LON_MAX = 255        # longitud de 8 bits
CMD_LMAX = 63        # longitud de 6 bits


def hash24(texto):
    h = 0
    for ch in texto.upper():
        h = ((h << 5) | (h >> (HASH_W - 5))) & MASCARA
        h ^= ord(ch)
    return h


# Pliegues candidatos del hash a 8 bits; se usa el primero sin colisiones.
# (nombre, funcion python, expresion Verilog sobre h[23:0])
PLIEGUES = [
    ("xor3", lambda h: (h ^ (h >> 8) ^ (h >> 16)) & 0xFF, "h[7:0] ^ h[15:8] ^ h[23:16]"),
    ("bajo", lambda h: h & 0xFF, "h[7:0]"),
    ("medio", lambda h: (h >> 8) & 0xFF, "h[15:8]"),
    ("alto", lambda h: (h >> 16) & 0xFF, "h[23:16]"),
    ("xor2a", lambda h: (h ^ (h >> 8)) & 0xFF, "h[7:0] ^ h[15:8]"),
    ("xor2b", lambda h: (h ^ (h >> 16)) & 0xFF, "h[7:0] ^ h[23:16]"),
    ("rot", lambda h: ((h >> 3) ^ (h >> 13)) & 0xFF, "h[10:3] ^ h[20:13]"),
]


# ---------------------------------------------------------------- microprograma
# Microinstruccion de 36 bits:
#   [2:0]   tipo   NOP, TXT, CHR, NUM, RDM (D <= M; si frq_ok = 0 salta a tgt),
#                  RDN (fr_n <= N), CHK (M otra vez: distinta -> pc-2; M = 0 -> tgt)
#   [5:3]   flujo  SIG, FIN, LULT (si ch = ch_ult sigue, si no ch++ y salta), LMAX (hasta
#                  ch = NUM_CH-1), L7 (hasta ch = 7), JMP, FULT (si ch = ch_ult fin, si no
#                  ch++ y salta)
#   [6]     clr    ch <= 0 al terminar el paso
#   [8:7]   campo  rd_campo (0 snap, 1 fin, 2 N, 3 M); en NUM con fuente CFG: 0 SRC, 1 FILT
#   [15:9]  tgt    direccion de salto
#   [32:16] arg    TXT: {dir[8:0], lon[7:0]}; CHR: caracter; NUM: {fuente[2:0] en [11:9],
#                  divide en [4], decimales en [3:0]}
#   [35:33] sel    TXT: 0 fijo, 1 estado, 2 modo; CHR: 0 fijo, 1 digito del canal,
#                  2 digito de error, 3 bit de alarma, 4 flanco, 5 coma de lista, 6 digito de lista
TIPOS = {"NOP": 0, "TXT": 1, "CHR": 2, "NUM": 3, "RDM": 4, "RDN": 5, "CHK": 6}
FLUJOS = {"SIG": 0, "FIN": 1, "LULT": 2, "LMAX": 3, "L7": 4, "JMP": 5, "FULT": 6}
FUENTES = {"RD": 0, "T": 1, "REST": 2, "WARN": 3, "CFG": 4, "TF": 5, "FRN": 6, "D": 7}
SEL_TXT = {"FIJO": 0, "ESTADO": 1, "MODO": 2}
SEL_CHR = {"FIJO": 0, "CHDIG": 1, "ERRDIG": 2, "ALMBIT": 3, "EDGE": 4, "LCOMA": 5, "LDIG": 6}
MICRO_N = 128


def P(tipo, a=None, flujo="SIG", tgt=None, clr=False, campo=0, sel="FIJO", fuente="RD",
      div=False, dec=0, etiqueta=None):
    return dict(tipo=tipo, a=a, flujo=flujo, tgt=tgt, clr=clr, campo=campo, sel=sel,
                fuente=fuente, div=div, dec=dec, etiqueta=etiqueta)


# Programas de cada respuesta. Una etiqueta marca un paso para los saltos.
PROGRAMAS = [
    ("OK",   [P("TXT", "OK"), P("TXT", "CRLF", "FIN")]),
    ("ERR",  [P("TXT", "ERR"), P("CHR", sel="ERRDIG"), P("TXT", "CRLF", "FIN")]),
    ("IDN",  [P("TXT", "IDN"), P("TXT", "CRLF", "FIN")]),
    ("HELP", [P("TXT", "HELP"), P("TXT", "CRLF", "FIN")]),
    ("STAT", [P("TXT", "STAT"), P("TXT", sel="ESTADO"), P("TXT", "MODO_EQ"),
              P("TXT", sel="MODO"), P("TXT", "CH_EQ", clr=True),
              P("CHR", sel="LCOMA", etiqueta="lst"),
              P("CHR", sel="LDIG", flujo="LMAX", tgt="lst"),
              P("TXT", "T_EQ"), P("NUM", fuente="T", dec=9), P("TXT", "REST_EQ"),
              P("NUM", fuente="REST"), P("TXT", "ALM_EQ", clr=True),
              P("CHR", sel="ALMBIT", flujo="L7", tgt="bit", etiqueta="bit"),
              P("TXT", "CRLF", "FIN")]),
    ("CNT",  [P("TXT", "CNT_T"), P("NUM", fuente="T", dec=9),
              P("TXT", "C", etiqueta="c"), P("CHR", sel="CHDIG"), P("CHR", "="),
              P("NUM", fuente="RD", campo=0, flujo="LULT", tgt="c"),
              P("TXT", "CRLF", "FIN")]),
    ("FIN",  [P("TXT", "FIN_T"), P("NUM", fuente="TF", dec=9),
              P("TXT", "C", etiqueta="c"), P("CHR", sel="CHDIG"), P("CHR", "="),
              P("NUM", fuente="RD", campo=1, flujo="LULT", tgt="c"),
              P("TXT", "CRLF", "FIN")]),
    ("FRQ",  [P("TXT", "FRQ", etiqueta="ini"), P("CHR", sel="CHDIG"), P("CHR", "="),
              P("RDM", campo=3, tgt="nan"),
              P("RDN", campo=2),
              P("CHK", campo=3, tgt="nan"),
              P("NUM", fuente="FRN", div=True, dec=3), P("TXT", "N_EQ"), P("NUM", fuente="FRN"),
              P("TXT", "M_EQ"), P("NUM", fuente="D", flujo="JMP", tgt="fin"),
              P("TXT", "NAN", etiqueta="nan"),
              P("TXT", "CRLF", "FULT", tgt="ini", etiqueta="fin")]),
    ("CH",   [P("TXT", "CH"), P("CHR", sel="CHDIG"), P("TXT", "SRC_EQ"),
              P("NUM", fuente="CFG", campo=0), P("TXT", "EDGE_EQ"), P("CHR", sel="EDGE"),
              P("TXT", "FILT_EQ"), P("NUM", fuente="CFG", campo=1), P("TXT", "CRLF", "FIN")]),
    ("ALM",  [P("TXT", "ALM_SP", clr=True),
              P("CHR", sel="ALMBIT", flujo="L7", tgt="bit", etiqueta="bit"),
              P("TXT", "CRLF", "FIN")]),
    ("WARN", [P("TXT", "WARN"), P("NUM", fuente="WARN"), P("TXT", "CRLF", "FIN")]),
    ("MODO", [P("TXT", "MODO_SP"), P("TXT", sel="MODO"), P("TXT", "CRLF", "FIN")]),
]


def ensamblar(ubic):
    """Devuelve (lista de palabras de 36 bits, {programa: direccion de inicio})."""
    palabras, inicio = [], {}
    for nombre, pasos in PROGRAMAS:
        base = len(palabras)
        inicio[nombre] = base
        etq = {p["etiqueta"]: base + i for i, p in enumerate(pasos) if p["etiqueta"]}
        for i, p in enumerate(pasos):
            arg = 0
            if p["tipo"] == "TXT":
                sel = SEL_TXT[p["sel"]]
                if p["a"] is not None:
                    a, l = ubic[p["a"]]
                    arg = (a << 8) | l
            elif p["tipo"] == "CHR":
                sel = SEL_CHR[p["sel"]]
                if p["a"] is not None:
                    arg = ord(p["a"])
            else:
                sel = 0
                if p["tipo"] == "NUM":
                    arg = (FUENTES[p["fuente"]] << 9) | (int(p["div"]) << 4) | p["dec"]
            tgt = etq[p["tgt"]] if p["tgt"] else 0
            w = (TIPOS[p["tipo"]] | (FLUJOS[p["flujo"]] << 3) | (int(p["clr"]) << 6) |
                 (p["campo"] << 7) | (tgt << 9) | (arg << 16) | (sel << 33))
            palabras.append(w)
    if len(palabras) > MICRO_N:
        sys.exit("ERROR: el microprograma tiene %d pasos (max %d)" % (len(palabras), MICRO_N))
    return palabras, inicio


def construir_rom(textos):
    """Coloca los textos en la ROM. Un texto que ya aparece dentro de la ROM reutiliza esa
    direccion (ahorra bytes). Se colocan primero los mas largos."""
    rom = ""
    ubic = {}
    for nombre, txt in sorted(textos, key=lambda t: -len(t[1])):
        pos = rom.find(txt)
        if pos < 0:
            pos = len(rom)
            rom += txt
        ubic[nombre] = (pos, len(txt))
    return rom, ubic


def main():
    raiz = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    dir_gen = os.path.join(raiz, "rtl", "gen")
    os.makedirs(dir_gen, exist_ok=True)

    # --- comandos y colisiones ---
    claves = {}
    filas = []
    for i, (txt, nombre) in enumerate(COMANDOS):
        if not all(32 < ord(c) < 127 for c in txt):
            sys.exit("ERROR: el comando %r tiene caracteres no validos" % txt)
        if len(txt) > CMD_LMAX:
            sys.exit("ERROR: el comando %r es demasiado largo" % txt)
        h, l = hash24(txt), len(txt)
        if (l, h) in claves:
            sys.exit("ERROR: colision de hash entre %r y %r (L=%d H=%06X)"
                     % (claves[(l, h)], txt, l, h))
        claves[(l, h)] = txt
        filas.append((i + 1, txt, nombre, h, l))
    # comprobacion extra: tampoco hay colision solo por hash (informativo)
    solo_h = {}
    for _, txt, _, h, _ in filas:
        if h in solo_h:
            print("AVISO: %r y %r comparten hash; los distingue la longitud" % (solo_h[h], txt))
        solo_h[h] = txt

    lin = ["// Generado por herramientas/generar_tablas.py. NO EDITAR A MANO.",
           "// Comandos del interprete UART: codigo interno, hash de 24 bits y longitud.",
           "// Hash: h = rotl5(h) ^ c (24 bits), h0 = 0, c en mayusculas.",
           "localparam [4:0] CMD_NINGUNO = 5'd0;"]
    for cod, txt, nombre, h, l in filas:
        lin.append("localparam [4:0]  CMD_%s = 5'd%d;   // %s" % (nombre, cod, txt))
        lin.append("localparam [23:0] CMD_%s_H = 24'h%06X;" % (nombre, h))
        lin.append("localparam [5:0]  CMD_%s_L = 6'd%d;" % (nombre, l))
    lin.append("")
    lin.append("// Decodifica (longitud, hash) -> codigo interno (0 = desconocido)")
    lin.append("function [4:0] f_cmd_codigo;")
    lin.append("    input [5:0]  lon;")
    lin.append("    input [23:0] h;")
    lin.append("    begin")
    lin.append("        case ({lon, h})")
    for cod, txt, nombre, h, l in filas:
        lin.append("            {6'd%d, 24'h%06X}: f_cmd_codigo = 5'd%d;   // %s" % (l, h, cod, txt))
    lin.append("            default: f_cmd_codigo = 5'd0;")
    lin.append("        endcase")
    lin.append("    end")
    lin.append("endfunction")

    # --- tabla de comandos en M4K ---
    for nombre_p, fp, vexp in PLIEGUES:
        idx = [fp(h) for _, _, _, h, _ in filas]
        if len(set(idx)) == len(idx):
            break
    else:
        sys.exit("ERROR: ningun pliegue de 8 bits separa todos los comandos")
    lin.append("")
    lin.append("// Indice de la tabla de comandos (pliegue '%s' del hash, sin colisiones)" % nombre_p)
    lin.append("function [7:0] f_cmd_indice;")
    lin.append("    input [23:0] h;")
    lin.append("    f_cmd_indice = %s;" % vexp)
    lin.append("endfunction")
    tabla = [0] * TABLA_N
    for cod, txt, nombre, h, l in filas:
        tabla[fp(h)] = (cod << 30) | (l << 24) | h
    with open(os.path.join(dir_gen, "comandos.hex"), "w", newline="\n") as f:
        for v in tabla:
            f.write("%09X\n" % v)
    with open(os.path.join(dir_gen, "comandos.vh"), "w", newline="\n") as f:
        f.write("\n".join(lin) + "\n")

    # --- textos ---
    for nombre, txt in TEXTOS:
        if len(txt) == 0 or len(txt) > LON_MAX:
            sys.exit("ERROR: el texto %s tiene longitud %d (1..%d)" % (nombre, len(txt), LON_MAX))
        if any(ord(c) > 127 for c in txt):
            sys.exit("ERROR: el texto %s tiene caracteres no ASCII" % nombre)
    rom, ubic = construir_rom(TEXTOS)
    if len(rom) > ROM_MAX:
        sys.exit("ERROR: la ROM ocupa %d bytes (max %d)" % (len(rom), ROM_MAX))
    lin = ["// Generado por herramientas/generar_tablas.py. NO EDITAR A MANO.",
           "// Textos de la ROM: TXT_<NOMBRE> = {direccion[8:0], longitud[7:0]}",
           "localparam integer TXT_TAM = %d;" % len(rom)]
    for nombre, txt in TEXTOS:
        a, l = ubic[nombre]
        lin.append("localparam [16:0] TXT_%s = {9'd%d, 8'd%d};   // %r" % (nombre, a, l, txt))
    with open(os.path.join(dir_gen, "textos.vh"), "w", newline="\n") as f:
        f.write("\n".join(lin) + "\n")
    with open(os.path.join(dir_gen, "textos.hex"), "w", newline="\n") as f:
        for c in rom:
            f.write("%02X\n" % ord(c))

    print("comandos: %d (sin colisiones); tabla M4K con pliegue '%s'" % (len(filas), nombre_p))
    print("ROM de textos: %d bytes de %d" % (len(rom), ROM_MAX))

    # --- microprograma ---
    palabras, inicio = ensamblar(ubic)
    with open(os.path.join(dir_gen, "micro.hex"), "w", newline="\n") as f:
        for i in range(MICRO_N):
            f.write("%09X\n" % (palabras[i] if i < len(palabras) else 0))
    lin = ["// Generado por herramientas/generar_tablas.py. NO EDITAR A MANO.",
           "// Microprograma de respuestas: codigos de campos y direccion de inicio.",
           "localparam integer MICRO_N = %d;" % MICRO_N]
    for pre, tabla in (("UK", TIPOS), ("UF", FLUJOS), ("US", FUENTES),
                       ("UT", SEL_TXT), ("UC", SEL_CHR)):
        for k, v in tabla.items():
            lin.append("localparam [2:0] %s_%s = 3'd%d;" % (pre, k, v))
    for nombre, a in inicio.items():
        lin.append("localparam [6:0] UP_%s = 7'd%d;" % (nombre, a))
    with open(os.path.join(dir_gen, "micro.vh"), "w", newline="\n") as f:
        f.write("\n".join(lin) + "\n")
    print("microprograma: %d pasos de %d" % (len(palabras), MICRO_N))
    print("escrito en %s" % dir_gen)


if __name__ == "__main__":
    main()
