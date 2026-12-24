# Guía para hacer un programa en C# que controle el contador IBMETRO

Esta guía tiene todo lo necesario para escribir un programa de PC (C#, .NET) que maneje el contador
de pulsos FPGA por el puerto serie. Las respuestas que se muestran se tomaron de la placa real
(firmware v1.2, con LCD; la v1.3 solo cambia las fuentes por defecto, ver §0). La especificación completa está en `docs/especificacion.md`, donde §8 es
el protocolo y §11 tiene los cambios de la v1.1 y la v1.2. El cliente de Python
`herramientas/cliente_contador.py` sirve como ejemplo que ya funciona.

## 0. Cambios del firmware que afectan al programa C#

Lista para quien desarrolla la aplicación. Los cambios más nuevos van primero.

| Fecha | Versión | Cambio | Qué hay que cambiar en C# |
|---|---|---|---|
| 2026-12-23 | v1.3 | Fuentes por defecto: **CH1 = 1 (BNC1, 5 V)** y **CH2 = 3 (BNC2, 5 V)**. Antes eran 0 y 2 (rutas de 3,3 V). Valen al encender, con `*RST` y en los modos manual y automático. El programa se grabó en la memoria EPCS, así que la placa arranca sola con esto. | El `CH:SRC 1 1` / `CH:SRC 2 3` del arranque ya **no es obligatorio**: se puede dejar, porque no hace daño. Si el programa mostraba como fuentes iniciales 0 y 2, o las usaba como valor por defecto en la interfaz, cambiarlas a 1 y 3. Después de `*RST`, `CH? 1` responde `CH1 SRC=1 ...` y `CH? 2` responde `CH2 SRC=3 ...`. Los comandos y los formatos de respuesta **no cambian** (`*IDN?` sigue diciendo `1.0`). |
| 2026-12-24 | v1.3 (solo la guía) | Se documenta el filtro de ruido `CH:FILT` (§3.5), con el valor recomendado de 20 (200 ns) para los BNC con ruido. | Enviar `CH:FILT 1 20` y `CH:FILT 2 20` al conectar y después de `*RST`, porque el filtro no se guarda. Agregar el control "Filtro de ruido" por canal en la interfaz. |
| 2026-12-22 | v1.2 | LCD 1602 por I2C, que muestra el estado en los modos manual y automático. | Nada. El protocolo no cambia. |

---

## 1. Conexión

| Parámetro | Valor |
|---|---|
| Puerto | El del FT232RL de la placa: aparece como "USB Serial Port (COMx)", VID 0403, PID 6001 (en esta PC, COM5) |
| Velocidad | 115200 baudios |
| Formato | 8 bits de datos, sin paridad, 1 bit de parada (8N1), sin control de flujo |
| Fin de línea al enviar | `\n` (también se acepta `\r` o `\r\n`) |
| Fin de línea al recibir | `\r\n` siempre |
| Codificación | ASCII |

```csharp
var sp = new SerialPort("COM5", 115200, Parity.None, 8, StopBits.One)
{
    Handshake = Handshake.None,
    NewLine   = "\r\n",          // para ReadLine()
    Encoding  = Encoding.ASCII,
    ReadTimeout  = 2000,
    WriteTimeout = 1000,
    DtrEnable = false, RtsEnable = false
};
sp.Open();
sp.DiscardInBuffer();
```

- **COM11 es la CNC del laboratorio: el programa nunca debe abrirla.** Conviene buscar el puerto por
  VID/PID (0403:6001) o dejar que el usuario lo elija de una lista.
- Para comprobar que el puerto es el del contador, el primer comando debe ser `*IDN?`, y la respuesta tiene que ser
  `IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0`.

---

## 2. Reglas del protocolo

1. **Una línea por comando.** Como máximo 63 caracteres. Mayúsculas o minúsculas da igual. Los argumentos van
   separados por espacios.
2. **Cada comando recibe exactamente una respuesta**, en el mismo orden en que se enviaron. La única
   excepción es `FREQ?` sin canal, que responde **una línea por canal (4 líneas)**.
3. **Mensajes espontáneos**: son las líneas que empiezan con `!` (`!FIN`, `!WARN`, `!ALM`, `!MODO`). Pueden llegar
   en cualquier momento entre dos respuestas, pero **nunca cortan una respuesta**: salen después de ella.
4. **Errores**: `ERR <n>` ocupa el lugar de la respuesta, siempre en una sola línea, también en `FREQ?`.

| Código | Significado |
|---|---|
| `ERR 1` | Comando desconocido |
| `ERR 2` | Argumento inválido (fuera de rango, canal que no existe o formato) |
| `ERR 3` | No se permite en modo manual (`START`, `GATE`, `STOP` y `CLR` con el selector en manual) |
| `ERR 4` | Ocupado: ya hay una medición en curso (`START` o `GATE` en estado ARM o CONT) |
| `ERR 5` | Línea demasiado larga (más de 63 caracteres) |

5. **No hay que saturar la entrada.** El contador tiene un búfer de 512 bytes. Lo recomendado es esperar la
   respuesta de un comando antes de enviar el siguiente. Una respuesta tarda entre 50 y 70 ms.
6. **Canales**: hay 4 (C1 a C4). Una lista de canales va separada por comas, sin espacios: `1,2` o `1,3,4`.
   Si se omite la lista, se usa la máscara vigente.
7. **Números**: decimales sin signo de 32 bits en los argumentos. Los conteos son de 40 bits
   (hasta 1 099 511 627 775), así que en C# se guardan en `long`.

---

## 3. Comandos y respuestas

### 3.1 Identificación y estado

| Envío | Respuesta | Notas |
|---|---|---|
| `*IDN?` | `IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0` | |
| `*RST` | `OK` | Vuelve a la configuración por defecto y hace STOP y CLR. No borra las alarmas |
| `HELP?` | Una línea con los nombres de los 21 comandos separados por espacios | |
| `STAT?` | `STAT EST=FIN MODO=AUTO CH=1,2 T=10.000000000 REST=0 ALM=00000010` | Ver §4 |
| `ALM?` | `ALM 00000010` | 8 bits, b7 a la izquierda y b0 a la derecha |
| `ALM:CLR` | `OK` | Borra las alarmas |

### 3.2 Medición

| Envío | Respuesta | Efecto |
|---|---|---|
| `START [lista]` | `OK` | Conteo libre en los canales de la lista. Termina con `STOP` |
| `STOP` | `OK` y luego `!FIN ...` | Cierra la medición |
| `CLR` | `OK` | Pone los conteos en 0 y vuelve a IDLE. Si había una medición, la cancela sin `!FIN` |
| `GATE <ms> [lista]` | `OK` y, al terminar, `!FIN ...` | Cuenta exactamente `ms` milisegundos (1 a 2 592 000 000, es decir, 30 días) |
| `GATE:DEL <ms>` | `OK` | Retardo antes de abrir la compuerta (estado ARM). Por defecto 0 |
| `GATE:WARN <ms>` | `OK` | Envía `!WARN REST=<ms>` cuando falta ese tiempo. 0 = apagado |
| `GATE:MAN <ms>` | `OK` | Duración del conteo con el botón INICIO en modo manual. 0 = libre (se para con FINAL) |
| `COUNT? [n]` | `CNT T=1.205330100 C1=0 C2=0 C3=0 C4=0` | **Captura coherente**: todos los canales y el tiempo del mismo ciclo de reloj, al recibir el fin de línea. Con `n`, solo `Cn=` |
| `FINAL? [n]` | `FIN T=120.000000000 C1=3599940 C2=0 C3=0 C4=0` | Valores de la última medición cerrada |

Ejemplo real, con una compuerta de 2 minutos en el canal 1 y una señal de 30 kHz:
```
> GATE 120000 1
< OK
  ... (120 s) ...
< !FIN T=120.000000000 C1=3599940 C2=0 C3=0 C4=0
```

### 3.3 Frecuencia (recíproca, siempre activa)

| Envío | Respuesta |
|---|---|
| `FREQ?` | 4 líneas: `FRQ1=29999.499 N=29999 M=99998338`, `FRQ2=NAN`, `FRQ3=NAN`, `FRQ4=NAN` |
| `FREQ? 1` | 1 línea: `FRQ1=29999.499 N=29999 M=99998338` |
| `FREQ:GATE <ms>` | `OK`. Ventana de medida, de 1 a 40000 ms (por defecto 1000) |

- `f = N · 100 000 000 / M`, donde N = flancos menos 1 y M = ciclos de 10 ns entre el primer y el último flanco.
  Con N y M el programa puede calcular la frecuencia con más decimales si hace falta.
- `FRQn=NAN` quiere decir que hubo menos de 2 flancos en la ventana (sin señal). En ese caso no vienen N ni M.
- La frecuencia se mide todo el tiempo, aunque no haya conteo en curso. El valor es el de la **última ventana
  cerrada**. Si se cambia `FREQ:GATE`, `CH:SRC`, `CH:EDGE` o `CH:FILT`, se descarta la ventana actual y el valor nuevo llega después de 1 a 2 ventanas.

### 3.4 Configuración de canales

| Envío | Respuesta | Notas |
|---|---|---|
| `CH:SRC <n> <0..11>` | `OK` | Qué pin físico mide el canal n (ver la tabla de abajo) |
| `CH:EDGE <n> <R\|F\|B\|O>` | `OK` | Flanco: R = subida, F = bajada, B = ambos, O = apagado |
| `CH:FILT <n> <0..255>` | `OK` | Filtro antirrebote: el nivel tiene que mantenerse ese número de ciclos de 10 ns |
| `CH? <n>` | `CH1 SRC=1 EDGE=R FILT=0` | |

**Fuentes físicas** (0..11):

| Fuente | Entrada |
|---|---|
| 0 | BNC1, ruta de 3,3 V |
| **1** | **BNC1, ruta de 5 V** (la que se usa con la placa configurada a 5 V) |
| 2 | BNC2, ruta de 3,3 V |
| **3** | **BNC2, ruta de 5 V** |
| 4–7 | Conector RJ3 (S++, S−−, S_DIF, S_DIF_REG) |
| 8–11 | Conector RJ4 (S++, S−−, S_DIF, S_DIF_REG) |

Por defecto (**desde la v1.3**): **CH1 = 1 (BNC1, 5 V)**, **CH2 = 3 (BNC2, 5 V)**, CH3 = 6 y CH4 = 10. Es la
configuración al encender, tras el reset largo y tras `*RST`, en modo manual y en modo automático. Con los BNC a 5 V el
programa **ya no necesita** enviar `CH:SRC` al arrancar. `CH:SRC` solo hace falta para usar otra entrada, y esa elección
se pierde al apagar la placa o con `*RST`.

### 3.5 Filtro de ruido (`CH:FILT`): cómo activarlo desde el programa

Cada canal tiene un **filtro digital**. Un cambio de nivel en la entrada solo se acepta si dura `n` ciclos
seguidos de 10 ns. Los picos de ruido más cortos que `n × 10 ns` se ignoran y no se cuentan. Es el equivalente al
"filtro de ruido" de un contador comercial. Análisis de la señal real: `docs/analisis_senal_entrada.md`.

**Cosas importantes para el programa:**

- **Viene apagado** (`FILT=0`). **No se guarda**: se pierde al apagar la placa, con el reset largo y con `*RST`. Por
  eso el programa tiene que **enviarlo cada vez que se conecta**, y otra vez después de cada `*RST`.
- Se configura **por canal**: `CH:FILT 1 20` afecta solo a CH1.
- También funciona con el selector en **modo manual** (solo `START`, `GATE`, `STOP` y `CLR` dan `ERR 3`).
- Mejor cambiarlo **antes** de empezar una medición, no durante una compuerta.
- Cambiarlo descarta la ventana de frecuencia en curso. El siguiente `FREQ?` válido llega después de 1 a 2
  ventanas de `FREQ:GATE`.
- Para comprobarlo: `CH? 1` responde `CH1 SRC=1 EDGE=R FILT=20`.

**Qué valor usar:**

| `CH:FILT` | Ignora picos de menos de | Frecuencia máxima que deja pasar (ciclo de 50 %) | Uso |
|---|---|---|---|
| 0 | — (apagado) | ~50 MHz | señal limpia de alta frecuencia |
| 10 | 100 ns | ~5 MHz | ruido leve |
| **20** | **200 ns** | **~2,5 MHz** | **recomendado para los pulsos de los BNC (kHz) con ruido** |
| 100 | 1 µs | ~500 kHz | ruido fuerte, señal lenta |
| 255 | 2,55 µs | ~196 kHz | máximo |

La regla: el filtro tiene que ser **más corto que el pulso más angosto** de la señal. Si no, se pierden pulsos.
Frecuencia máxima ≈ 1 / (2 × n × 10 ns).

**Código C#** (con la clase `ContadorIbmetro` del §7):

```csharp
// Al conectar (y después de cada *RST): filtro de 200 ns en los dos BNC
await c.OrdenAsync("CH:FILT 1 20");
await c.OrdenAsync("CH:FILT 2 20");

// Comprobar que quedó aplicado
var cfg = RxCfg.Match((await c.EnviarAsync("CH? 1"))[0]);
int filt = int.Parse(cfg.Groups[4].Value);              // 20

// Convertir entre el valor del comando y lo que se muestra al usuario
static double FiltroNs(int n)      => n * 10.0;                          // 20 -> 200 ns
static double FrecMaxHz(int n)     => n == 0 ? 50e6 : 1.0 / (2 * n * 10e-9); // 20 -> 2,5 MHz
static int    NDesdeNs(double ns)  => Math.Clamp((int)Math.Round(ns / 10.0), 0, 255);
```

**En la interfaz:** por cada canal, un control "Filtro de ruido" (por ejemplo, un `NumericUpDown` de 0 a 2550 ns en
pasos de 10, o una lista con Apagado / 100 ns / 200 ns / 1 µs). Al lado, la **frecuencia máxima** que permite ese
valor. Hay que guardar la elección en la configuración del programa y reenviarla al reconectar.

---

## 4. Estado (`STAT?`) y alarmas

`STAT EST=<estado> MODO=<modo> CH=<lista> T=<s> REST=<ms> ALM=<bits>`

| Campo | Valores |
|---|---|
| `EST` | `IDLE` (sin medir), `ARM` (esperando `GATE:DEL`), `CONT` (contando), `FIN` (medición cerrada) |
| `MODO` | `AUTO` (se controla por UART) o `MAN` (se controla con los botones; UART solo consulta) |
| `CH` | Canales activos, por ejemplo `1,2` |
| `T` | Tiempo transcurrido, en segundos con 9 decimales |
| `REST` | Milisegundos que faltan para cerrar la compuerta (0 si no hay compuerta) |
| `ALM` | 8 bits, b7 a la izquierda |

**Bits de alarma** (se mantienen hasta `ALM:CLR`):

| Bit | Significado |
|---|---|
| 0 | Desborde de un contador (2^40) |
| 1 | Pérdida de señal: un canal activo pasó una ventana de frecuencia sin flancos mientras contaba |
| 2 | Error de trama o desborde en la recepción UART |
| 3 | Comando inválido recibido |
| 4 | Búfer de transmisión lleno |
| 5 | El PLL de 100 MHz perdió el enganche |
| 6, 7 | Sin uso (siempre 0) |

En C#, para leer el bit k: `int alm = Convert.ToInt32("00000010", 2); bool perdida = (alm >> 1 & 1) == 1;`

---

## 5. Mensajes espontáneos

| Mensaje | Cuándo llega |
|---|---|
| `!FIN T=<s> C1=<n> C2=<n> C3=<n> C4=<n>` | Al cerrar cualquier medición (fin de `GATE`, `STOP` o el botón FINAL). Trae el **conteo final exacto** |
| `!WARN REST=<ms>` | Cuando a la compuerta le faltan `GATE:WARN` ms |
| `!ALM <bits>` | Cuando aparece un bit de alarma nuevo |
| `!MODO AUTO` / `!MODO MAN` | Cuando se mueve el selector |

Si coinciden varios, el orden es WARN, FIN, ALM y MODO.

---

## 6. Expresiones regulares para interpretar las respuestas

```csharp
static readonly Regex RxCnt  = new(@"^(CNT|FIN|!FIN) T=(\d+\.\d{9})((?: C\d=\d+)+)$");
static readonly Regex RxCh   = new(@"C(\d)=(\d+)");                         // sobre el grupo 3 anterior
static readonly Regex RxFrq  = new(@"^FRQ(\d)=(NAN|\d+\.\d{3})(?: N=(\d+) M=(\d+))?$");
static readonly Regex RxStat = new(@"^STAT EST=(\w+) MODO=(\w+) CH=([\d,]*) T=(\d+\.\d{9}) REST=(\d+) ALM=([01]{8})$");
static readonly Regex RxAlm  = new(@"^!?ALM ([01]{8})$");
static readonly Regex RxWarn = new(@"^!WARN REST=(\d+)$");
static readonly Regex RxModo = new(@"^!MODO (AUTO|MAN)$");
static readonly Regex RxCfg  = new(@"^CH(\d) SRC=(\d+) EDGE=([RFBO]) FILT=(\d+)$");
static readonly Regex RxErr  = new(@"^ERR (\d)$");
```

Los números con decimales se convierten con la cultura invariante, porque el punto es el separador decimal:
`decimal.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture)`. Para el tiempo conviene `decimal` y no
`double`, así se conservan los 9 decimales exactos.

---

## 7. Arquitectura recomendada para el programa

El punto delicado es que los mensajes espontáneos (`!FIN`, por ejemplo) se mezclan con las respuestas.
La solución:

1. **Un solo hilo lector** que lee líneas completas (`ReadLine`) todo el tiempo.
2. Si la línea empieza con `!`, es un **evento**: se dispara `FinRecibido`, `AvisoRecibido`, etc.
3. Si no, es la **respuesta al comando pendiente**: se entrega por una cola o un `TaskCompletionSource`.
4. **Un comando a la vez**: un `SemaphoreSlim` asegura que no se envíe el siguiente hasta tener la respuesta.
5. Para `FREQ?` sin canal hay que esperar 4 líneas, salvo que la primera sea `ERR`.

```csharp
using System.Collections.Concurrent;
using System.Globalization;
using System.IO.Ports;
using System.Text;
using System.Text.RegularExpressions;

public sealed class ContadorIbmetro : IDisposable
{
    private readonly SerialPort _sp;
    private readonly BlockingCollection<string> _respuestas = new();
    private readonly SemaphoreSlim _uno = new(1, 1);
    private readonly Thread _lector;
    private volatile bool _vivo = true;

    public event Action<Medicion>? FinRecibido;      // !FIN
    public event Action<int>?      AvisoRecibido;    // !WARN REST=ms
    public event Action<string>?   AlarmaRecibida;   // !ALM bits
    public event Action<bool>?     ModoCambiado;     // !MODO (true = manual)

    public ContadorIbmetro(string puerto)
    {
        if (puerto.Equals("COM11", StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("COM11 es la CNC: no usar.");
        _sp = new SerialPort(puerto, 115200, Parity.None, 8, StopBits.One)
              { NewLine = "\r\n", Encoding = Encoding.ASCII, ReadTimeout = 500 };
        _sp.Open();
        _sp.DiscardInBuffer();
        _lector = new Thread(Leer) { IsBackground = true };
        _lector.Start();
    }

    private void Leer()
    {
        while (_vivo)
        {
            string linea;
            try { linea = _sp.ReadLine().Trim(); }
            catch (TimeoutException) { continue; }
            catch (Exception) when (!_vivo) { return; }
            if (linea.Length == 0) continue;

            if (linea[0] == '!') Evento(linea);
            else _respuestas.Add(linea);
        }
    }

    private void Evento(string l)
    {
        if (l.StartsWith("!FIN"))       FinRecibido?.Invoke(Medicion.Parse(l));
        else if (l.StartsWith("!WARN")) AvisoRecibido?.Invoke(int.Parse(l[(l.IndexOf('=') + 1)..]));
        else if (l.StartsWith("!ALM"))  AlarmaRecibida?.Invoke(l[5..]);
        else if (l.StartsWith("!MODO")) ModoCambiado?.Invoke(l.EndsWith("MAN"));
    }

    /// Envía un comando y devuelve sus líneas de respuesta (1, o 4 para FREQ? sin canal).
    public async Task<string[]> EnviarAsync(string comando, int timeoutMs = 2000)
    {
        await _uno.WaitAsync();
        try
        {
            while (_respuestas.TryTake(out _)) { }            // descartar restos
            _sp.Write(comando + "\n");
            int lineas = comando.Trim().Equals("FREQ?", StringComparison.OrdinalIgnoreCase) ? 4 : 1;
            var r = new List<string>();
            for (int i = 0; i < lineas; i++)
            {
                if (!_respuestas.TryTake(out var l, timeoutMs))
                    throw new TimeoutException($"Sin respuesta a '{comando}'");
                r.Add(l);
                if (l.StartsWith("ERR")) break;
            }
            return r.ToArray();
        }
        finally { _uno.Release(); }
    }

    public async Task OrdenAsync(string comando)                // comandos que responden OK
    {
        var r = (await EnviarAsync(comando))[0];
        if (r != "OK") throw new ContadorException(comando, r);
    }

    public async Task<Medicion> ContarAhoraAsync() =>
        Medicion.Parse((await EnviarAsync("COUNT?"))[0]);

    public void Dispose() { _vivo = false; _sp.Close(); _lector.Join(1000); }
}

public sealed record Medicion(string Tipo, decimal Segundos, long[] Conteos)
{
    static readonly Regex Rx = new(@"^(!?FIN|CNT) T=(\d+\.\d+)((?: C\d=\d+)+)$");
    static readonly Regex RxC = new(@"C(\d)=(\d+)");
    public static Medicion Parse(string l)
    {
        var m = Rx.Match(l);
        if (!m.Success) throw new FormatException(l);
        var c = new long[4];
        foreach (Match x in RxC.Matches(m.Groups[3].Value))
            c[int.Parse(x.Groups[1].Value) - 1] = long.Parse(x.Groups[2].Value);
        return new(m.Groups[1].Value,
                   decimal.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture), c);
    }
}

public sealed class ContadorException(string cmd, string resp)
    : Exception($"'{cmd}' -> {resp}")
{
    public int Codigo => resp.StartsWith("ERR ") ? resp[4] - '0' : 0;
}
```

**Ejemplo de uso** (compuerta de 2 minutos en los dos BNC):

```csharp
using var c = new ContadorIbmetro("COM5");
var idn = (await c.EnviarAsync("*IDN?"))[0];           // comprobar que es el contador
// Desde la v1.3 CH1=1 y CH2=3 ya vienen por defecto; enviarlo no hace dano y
// sirve si alguien cambio las fuentes antes:
await c.OrdenAsync("CH:SRC 1 1");                       // BNC1 a 5 V
await c.OrdenAsync("CH:SRC 2 3");                       // BNC2 a 5 V
await c.OrdenAsync("GATE:WARN 1000");

var fin = new TaskCompletionSource<Medicion>();
c.FinRecibido += m => fin.TrySetResult(m);
c.AvisoRecibido += ms => Console.WriteLine($"Faltan {ms} ms");

await c.OrdenAsync("GATE 120000 1,2");
var r = await fin.Task;                                  // llega solo, sin consultar
Console.WriteLine($"T={r.Segundos} s  C1={r.Conteos[0]}  C2={r.Conteos[1]}");
```

---

## 8. Ideas para el programa interactivo

- **Panel de conexión**: lista de puertos (filtrando VID 0403/PID 6001 y sin COM11) y comprobación con `*IDN?`.
- **Configuración de canales**: fuente, flanco y filtro de ruido de cada canal (ver §3.5). Al conectar, se leen con `CH? n`
  y se reenvían los valores guardados en el programa (por ejemplo `CH:FILT 1 20`).
- **Conteo en vivo**: un temporizador cada 200–500 ms envía `COUNT?` y muestra los 4 conteos y el tiempo.
  No hay que bajar de unos 100 ms por consulta.
- **Compuerta**: campo de duración, casillas de canales, barra de progreso con `REST` de `STAT?`
  y resultado final con el evento `!FIN`.
- **Frecuencia**: `FREQ?` periódico (cada `FREQ:GATE` ms) y gráfico en el tiempo.
- **Estado y alarmas**: `STAT?` periódico y avisos con `!ALM`. Conviene mostrar los nombres de los bits.
- **Modo manual**: con `MODO=MAN` hay que deshabilitar START, GATE, STOP y CLR (responderían `ERR 3`).
  Se puede seguir consultando y mostrar el `!FIN` de las mediciones hechas con los botones.
- **Repetibilidad**: N compuertas seguidas y una tabla con la media y la desviación estándar, como la prueba
  de 5 × 120 s de `docs/seguimiento.md`.
- **Exportar**: guardar las mediciones en CSV con la fecha y la hora de la PC.
- **Reconexión**: si se pierde el puerto (se desconecta el USB), cerrar y volver a abrir.

---

## 9. Detalles que conviene saber

- **Coherencia**: `COUNT?` captura los 4 canales y el tiempo **en el mismo ciclo de reloj**, 5 ciclos (50 ns)
  después del bit de parada del fin de línea. La lectura no queda adelantada ni atrasada respecto de ese instante.
- **Compuerta exacta**: `GATE` cuenta ciclos de reloj, así que `T=120.000000000` es exacto. El `!FIN` llega
  con los conteos copiados en el ciclo de cierre.
- **Base de tiempo**: el reloj sale del oscilador de 50 MHz de la placa. Las pruebas dieron unos −16 ppm
  respecto del generador. Mientras no se calibre contra un patrón, el programa puede ofrecer un factor de
  corrección en ppm configurable.
- **El LCD y los LED** muestran el estado por su cuenta y no afectan a la UART.
- **Al encender la placa**, el contador arranca con la configuración por defecto (CH1 y CH2 en los BNC de 5 V desde la v1.3).
  Si el programa usa otras fuentes, filtros o flancos, hay que volver a enviar `CH:SRC`, `CH:FILT`, `CH:EDGE`
  y el resto de la configuración.
- **Cliente de referencia** en Python: `python -I herramientas/cliente_contador.py --puerto COM5`
  (modo interactivo) o `--lista "*IDN?" "STAT?"`.
