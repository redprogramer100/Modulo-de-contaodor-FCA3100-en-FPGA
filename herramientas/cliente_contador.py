# -*- coding: utf-8 -*-
"""Cliente de PC del contador de pulsos IBMETRO (FPGA EP2C5T144) por UART.

Protocolo: docs/especificacion.md, seccion 8 (ASCII, 115200 8N1, lineas con CRLF).

Uso:
  python -I herramientas/cliente_contador.py --puerto COM5                 # modo interactivo
  python -I herramientas/cliente_contador.py --puerto COM5 --lista "*IDN?" "STAT?"
  python -I herramientas/cliente_contador.py --puerto COM5 --prueba-basica
  python -I herramientas/cliente_contador.py --puertos                     # lista puertos

SEGURIDAD: COM11 es el controlador de la CNC del taller y se congela si recibe datos.
Este cliente se niega a abrirlo (PUERTOS_PROHIBIDOS).
"""
import argparse
import re
import sys
import threading
import time

try:
    import serial
    import serial.tools.list_ports
except ImportError:  # pragma: no cover
    serial = None

PUERTOS_PROHIBIDOS = {"COM11"}
NUM_CH = 4          # canales del firmware (parametro NUM_CH, especificacion 1.1 sec. 11)
BAUD = 115200
FIN_LINEA = b"\r\n"


class PuertoProhibido(Exception):
    pass


def _nombre_normal(puerto):
    p = puerto.strip().upper()
    if p.startswith("\\\\.\\"):
        p = p[4:]
    return p


def comprobar_puerto(puerto):
    if _nombre_normal(puerto) in PUERTOS_PROHIBIDOS:
        raise PuertoProhibido("El puerto %s esta bloqueado (CNC del taller). No se abre." % puerto)


class Contador:
    """Conexion con la placa. Separa las respuestas de los mensajes espontaneos (!...)."""

    def __init__(self, puerto, baud=BAUD, timeout=2.0, eco_espontaneos=None, num_ch=NUM_CH):
        comprobar_puerto(puerto)
        if serial is None:
            raise RuntimeError("Falta pyserial: python -m pip install pyserial")
        self.timeout = timeout
        self.num_ch = num_ch
        self.ser = serial.Serial(puerto, baud, bytesize=8, parity="N", stopbits=1, timeout=0.05)
        self._lineas = []           # respuestas pendientes
        self.espontaneos = []       # (hora, texto) de mensajes !...
        self._eco = eco_espontaneos
        self._cv = threading.Condition()
        self._vivo = True
        self._hilo = threading.Thread(target=self._lector, daemon=True)
        self._hilo.start()

    # ---------------------------------------------------------------- bajo nivel
    def _lector(self):
        buf = b""
        while self._vivo:
            try:
                datos = self.ser.read(256)
            except Exception:
                break
            if not datos:
                continue
            buf += datos
            while True:
                i = buf.find(b"\n")
                if i < 0:
                    break
                lin = buf[:i].rstrip(b"\r").decode("ascii", "replace")
                buf = buf[i + 1:]
                with self._cv:
                    if lin.startswith("!"):
                        self.espontaneos.append((time.time(), lin))
                        if self._eco:
                            self._eco(lin)
                    else:
                        self._lineas.append(lin)
                    self._cv.notify_all()

    def cerrar(self):
        self._vivo = False
        try:
            self._hilo.join(0.5)
        finally:
            self.ser.close()

    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.cerrar()

    def enviar(self, linea):
        if len(linea) > 63:
            raise ValueError("linea de mas de 63 caracteres")
        self.ser.write(linea.encode("ascii") + FIN_LINEA)

    def leer_linea(self, timeout=None):
        fin = time.time() + (self.timeout if timeout is None else timeout)
        with self._cv:
            while not self._lineas:
                rest = fin - time.time()
                if rest <= 0:
                    raise TimeoutError("sin respuesta")
                self._cv.wait(rest)
            return self._lineas.pop(0)

    def comando(self, linea, n_lineas=1, timeout=None):
        """Envia un comando y devuelve la lista de lineas de respuesta."""
        with self._cv:
            self._lineas.clear()
        self.enviar(linea)
        return [self.leer_linea(timeout) for _ in range(n_lineas)]

    def esperar_espontaneo(self, prefijo, timeout):
        fin = time.time() + timeout
        with self._cv:
            while True:
                for k, (_, txt) in enumerate(self.espontaneos):
                    if txt.startswith(prefijo):
                        return self.espontaneos.pop(k)[1]
                rest = fin - time.time()
                if rest <= 0:
                    raise TimeoutError("no llego %s" % prefijo)
                self._cv.wait(rest)

    # ---------------------------------------------------------------- comandos
    @staticmethod
    def _lista(canales):
        if canales is None:
            return ""
        if isinstance(canales, int):
            canales = [canales]
        return " " + ",".join(str(int(c)) for c in canales)

    @staticmethod
    def _ok(resp):
        if resp[0] != "OK":
            raise RuntimeError(resp[0])
        return True

    def idn(self):
        return self.comando("*IDN?")[0]

    def rst(self):
        return self._ok(self.comando("*RST"))

    def ayuda(self):
        return self.comando("HELP?")[0]

    def estado(self):
        return parsear_stat(self.comando("STAT?")[0])

    def start(self, canales=None):
        return self._ok(self.comando("START" + self._lista(canales)))

    def stop(self):
        return self._ok(self.comando("STOP"))

    def clr(self):
        return self._ok(self.comando("CLR"))

    def gate(self, ms, canales=None):
        return self._ok(self.comando("GATE %d%s" % (ms, self._lista(canales))))

    def gate_retardo(self, ms):
        return self._ok(self.comando("GATE:DEL %d" % ms))

    def gate_aviso(self, ms):
        return self._ok(self.comando("GATE:WARN %d" % ms))

    def gate_manual(self, ms):
        return self._ok(self.comando("GATE:MAN %d" % ms))

    def conteo(self, canal=None):
        return parsear_conteo(self.comando("COUNT?" + ("" if canal is None else " %d" % canal))[0])

    def final(self, canal=None):
        return parsear_conteo(self.comando("FINAL?" + ("" if canal is None else " %d" % canal))[0])

    def frecuencia(self, canal=None):
        n = self.num_ch if canal is None else 1
        lineas = self.comando("FREQ?" + ("" if canal is None else " %d" % canal), n_lineas=n)
        if lineas[0].startswith("ERR"):
            raise RuntimeError(lineas[0])
        return [parsear_frec(l) for l in lineas]

    def ventana_frec(self, ms):
        """FREQ:GATE <ms>, 1..40000 ms (fuera de rango el FPGA responde ERR 2)."""
        return self._ok(self.comando("FREQ:GATE %d" % ms))

    def canal_flanco(self, n, flanco):
        return self._ok(self.comando("CH:EDGE %d %s" % (n, flanco)))

    def canal_fuente(self, n, fuente):
        return self._ok(self.comando("CH:SRC %d %d" % (n, fuente)))

    def canal_filtro(self, n, ciclos):
        return self._ok(self.comando("CH:FILT %d %d" % (n, ciclos)))

    def canal(self, n):
        return self.comando("CH? %d" % n)[0]

    def alarmas(self):
        return self.comando("ALM?")[0]

    def borrar_alarmas(self):
        return self._ok(self.comando("ALM:CLR"))


# -------------------------------------------------------------------- analisis de respuestas
def _pares(texto):
    return dict(re.findall(r"(\w+)=(\S+)", texto))


def parsear_conteo(linea):
    """'CNT T=1.000000000 C1=5 ...' -> {'T': 1.0, 'C1': 5, ...}"""
    if linea.startswith("ERR"):
        raise RuntimeError(linea)
    d = _pares(linea)
    r = {"T": float(d.pop("T"))}
    for k, v in d.items():
        r[k] = int(v)
    return r


def parsear_frec(linea):
    """'FRQ1=1000.000 N=1000 M=100000000' -> {'canal':1, 'f':1000.0, 'N':..., 'M':...}"""
    m = re.match(r"FRQ(\d)=(\S+)(?: N=(\d+) M=(\d+))?", linea)
    if not m:
        raise RuntimeError(linea)
    f = None if m.group(2) == "NAN" else float(m.group(2))
    return {"canal": int(m.group(1)), "f": f,
            "N": int(m.group(3)) if m.group(3) else None,
            "M": int(m.group(4)) if m.group(4) else None}


def parsear_stat(linea):
    if linea.startswith("ERR"):
        raise RuntimeError(linea)
    return _pares(linea)


# -------------------------------------------------------------------- modos
def listar_puertos():
    if serial is None:
        print("Falta pyserial: python -m pip install pyserial")
        return
    for p in serial.tools.list_ports.comports():
        marca = "  (BLOQUEADO)" if _nombre_normal(p.device) in PUERTOS_PROHIBIDOS else ""
        print("%-8s %s [%s]%s" % (p.device, p.description, p.hwid, marca))


def modo_lista(c, comandos):
    for cmd in comandos:
        n = c.num_ch if cmd.strip().upper() == "FREQ?" else 1
        t0 = time.time()
        try:
            resp = c.comando(cmd, n_lineas=n)
        except TimeoutError:
            resp = ["(sin respuesta)"]
        dt = (time.time() - t0) * 1000
        for r in resp:
            print("%-14s -> %s   [%.1f ms]" % (cmd, r, dt))
    time.sleep(0.2)
    for _, txt in c.espontaneos:
        print("espontaneo     -> %s" % txt)


def prueba_basica(c):
    """*IDN?, *RST, STAT?, GATE 1000, espera !FIN y luego FREQ?."""
    pasos = [("*IDN?", 1), ("*RST", 1), ("STAT?", 1), ("GATE 1000", 1)]
    for cmd, n in pasos:
        t0 = time.time()
        resp = c.comando(cmd, n)
        print("%-10s -> %s   [%.1f ms]" % (cmd, resp[0], (time.time() - t0) * 1000))
    t0 = time.time()
    fin = c.esperar_espontaneo("!FIN", timeout=3.0)
    print("espera     -> %s   [%.1f ms]" % (fin, (time.time() - t0) * 1000))
    t0 = time.time()
    for l in c.comando("FREQ?", c.num_ch):
        print("FREQ?      -> %s" % l)
    print("            [%.1f ms]" % ((time.time() - t0) * 1000))


def interactivo(c):
    print("Modo interactivo. Escribe comandos (HELP? para la lista); 'salir' para terminar.")
    while True:
        try:
            lin = input("> ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            break
        if not lin:
            continue
        if lin.lower() in ("salir", "exit", "quit"):
            break
        try:
            c.enviar(lin)
        except ValueError as e:
            print("!! %s" % e)
            continue
        n = c.num_ch if lin.upper() == "FREQ?" else 1
        for _ in range(n):
            try:
                r = c.leer_linea()
            except TimeoutError:
                print("(sin respuesta)")
                break
            print(r)
            if r.startswith("ERR"):
                break


def main(argv=None):
    ap = argparse.ArgumentParser(description="Cliente del contador IBMETRO por UART")
    ap.add_argument("--puerto", help="puerto serie del FT232RL (p. ej. COM5)")
    ap.add_argument("--baud", type=int, default=BAUD)
    ap.add_argument("--canales", type=int, default=NUM_CH, help="NUM_CH del firmware (4)")
    ap.add_argument("--puertos", action="store_true", help="lista los puertos y sale")
    ap.add_argument("--lista", nargs="+", metavar="CMD", help="envia estos comandos y sale")
    ap.add_argument("--prueba-basica", action="store_true", help="secuencia de humo")
    a = ap.parse_args(argv)

    if a.puertos:
        listar_puertos()
        return 0
    if not a.puerto:
        ap.error("falta --puerto (usa --puertos para verlos)")
    try:
        comprobar_puerto(a.puerto)
    except PuertoProhibido as e:
        print("ERROR: %s" % e)
        return 2

    eco = (lambda t: print("\n%s" % t)) if not (a.lista or a.prueba_basica) else None
    with Contador(a.puerto, a.baud, eco_espontaneos=eco, num_ch=a.canales) as c:
        if a.lista:
            modo_lista(c, a.lista)
        elif a.prueba_basica:
            prueba_basica(c)
        else:
            interactivo(c)
    return 0


if __name__ == "__main__":
    sys.exit(main())
