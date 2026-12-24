# Módulo contador de pulsos tipo FCA3100 en FPGA

Contador de pulsos y frecuencímetro de **4 canales** para la placa **IBMETRO**, hecho en Verilog para una
FPGA **Altera Cyclone II EP2C5T144C8**. Se inspira en los contadores de laboratorio Tektronix FCA3000/3100
y en las tarjetas NI X Series:

- **Conteo coherente:** todos los canales y el tiempo se capturan en el mismo ciclo de reloj de 10 ns.
- **Compuerta por tiempo exacta:** `GATE 120000` cuenta exactamente 120,000000000 s y avisa con `!FIN`.
- **Frecuencia recíproca** en cada canal, siempre activa.
- **Protocolo ASCII por UART** (115200 8N1) para la PC.
- **Modo manual** con botones y **pantalla LCD 1602** por I2C.
- **LED** de estado y de alarmas.

> Proyecto de grado. Versión del firmware: **v1.3** (CH1 y CH2 leen los BNC de 5 V por defecto).

---

## Contenido

1. [Resultados en la placa](#1-resultados-en-la-placa)
2. [Arquitectura](#2-arquitectura)
3. [Cómo funciona una medición](#3-cómo-funciona-una-medición)
4. [Protocolo UART](#4-protocolo-uart)
5. [Modo manual, LCD y LED](#5-modo-manual-lcd-y-led)
6. [Pines](#6-pines)
7. [Estructura del repositorio](#7-estructura-del-repositorio)
8. [Compilar, simular y programar](#8-compilar-simular-y-programar)
9. [Señal de entrada y ruido](#9-señal-de-entrada-y-ruido)
10. [Documentación](#10-documentación)

---

## 1. Resultados en la placa

| Prueba | Resultado |
|---|---|
| Compuerta de 120 s en el canal 1, 5 repeticiones, señal de 30 kHz | 3599940, 3599939, 3599940, 3599940, 3599940 (desviación típica 0,45 cuentas) |
| Compuerta de 120 s en 2 canales a la vez, 5 repeticiones | C1 = 5999904 y C2 = 1199981 en las 5 |
| Tiempo de la compuerta | `T=120.000000000` exacto en todas |
| 200 lecturas `COUNT?` con la señal entrando | 0 incoherentes |
| Recursos de la FPGA | 4258 / 4608 LE (92 %), 9 M4K, Fmax 110 MHz con un reloj de 100 MHz |

La **repetibilidad** es de ±1 cuenta. El error común de unos −16 ppm frente al valor nominal viene del
oscilador de la placa o del generador. Para tener **trazabilidad** hay que calibrar contra un patrón
(ver `docs/seguimiento.md`).

---

## 2. Arquitectura

Un solo dominio de reloj de **100 MHz**: un PLL multiplica por 2 el oscilador de 50 MHz. El reset es síncrono,
y toda señal externa pasa por un sincronizador de 2 flip-flops.

```mermaid
flowchart LR
    subgraph Entradas
        BNC1[BNC1 5 V<br/>fuente 1]
        BNC2[BNC2 5 V<br/>fuente 3]
        OTRAS[otras 10 fuentes<br/>3,3 V / RJ3 / RJ4]
        BTN[botones<br/>INICIO / FINAL / RESET]
        SEL[selector<br/>MANUAL / AUTO]
    end

    subgraph FPGA["FPGA EP2C5T144C8 · 100 MHz"]
        PLL[pll_sys<br/>50→100 MHz]
        NUC[nucleo_medicion<br/>contadores 40 b · compuerta<br/>frecuencia recíproca]
        INT[interprete_uart<br/>comandos ASCII]
        LCDM[lcd_estado<br/>I2C 400 kHz]
        LEDM[leds_estado]
    end

    PC[(PC<br/>FT232RL · COM)]
    LCD[[LCD 1602<br/>PCF8574 0x27]]
    LEDS((5 LED))

    BNC1 --> NUC
    BNC2 --> NUC
    OTRAS --> NUC
    BTN --> NUC
    SEL --> NUC
    PLL --> NUC
    NUC <--> INT
    NUC --> LCDM
    NUC --> LEDM
    INT <-->|115200 8N1| PC
    LCDM --> LCD
    LEDM --> LEDS
```

### Jerarquía de módulos (`rtl/`)

```mermaid
flowchart TD
    TOP[contador_top] --> PLL[pll_sys]
    TOP --> RST[reset_sys]
    TOP --> NUC[nucleo_medicion]
    TOP --> INT[interprete_uart]
    TOP --> LED[leds_estado]
    TOP --> LCD[lcd_estado]

    NUC --> EC["entrada_canal ×4<br/>mux 12:1 · 2FF · filtro · flanco"]
    NUC --> CC["canal_contador ×4<br/>40 b · sombra · final"]
    NUC --> MF["medidor_frec ×4<br/>recíproco N/M"]
    NUC --> TG[temporizador_gate]
    NUC --> CTL["control_conteo<br/>IDLE/ARM/CONT/FIN"]
    NUC --> BOT[botones]

    INT --> RX[uart_rx]
    INT --> TX[uart_tx]
    INT --> FIFO["fifo_tx 512 B"]
    INT --> MD[mul_div_seq]
    INT --> BCD[bin2bcd_seq]
```

### Camino de una señal de entrada

```mermaid
flowchart LR
    P[pin físico] --> MUX["mux 12:1<br/>CH:SRC"] --> S2["sincronizador<br/>2 FF"] --> F["filtro antirrebote<br/>CH:FILT n × 10 ns"] --> E["detector de flanco<br/>CH:EDGE R/F/B/O"] --> C["contador 40 b"]
    E --> FR["medidor de<br/>frecuencia"]
    C -->|snap| SH["registro sombra<br/>COUNT?"]
    C -->|cierre de compuerta| FN["registro final<br/>FINAL? / !FIN"]
```

**Coherencia:** con `snap`, los 4 contadores y el tiempo se copian a registros sombra **en el mismo flanco
de reloj**. Por eso todos los valores de una respuesta `COUNT?` son del mismo instante.

---

## 3. Cómo funciona una medición

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> ARM: GATE / START con GATE:DEL > 0
    IDLE --> CONT: GATE / START / botón INICIO
    ARM --> CONT: termina el retardo
    CONT --> FIN: termina la compuerta / STOP / botón FINAL
    FIN --> CONT: nueva medición
    FIN --> IDLE: CLR
    CONT --> IDLE: CLR (cancela)
```

Ejemplo de una compuerta de 2 minutos en el canal 1:

```mermaid
sequenceDiagram
    participant PC
    participant FPGA
    PC->>FPGA: GATE 120000 1
    FPGA-->>PC: OK
    Note over FPGA: cuenta exactamente<br/>12 000 000 000 ciclos de 10 ns
    PC->>FPGA: COUNT?
    FPGA-->>PC: CNT T=45.120000000 C1=1353600 ...
    FPGA-->>PC: !FIN T=120.000000000 C1=3599940 C2=0 C3=0 C4=0
    PC->>FPGA: FREQ? 1
    FPGA-->>PC: FRQ1=29999.499 N=29999 M=99998338
```

---

## 4. Protocolo UART

**115200 baudios, 8N1.** Cada línea termina en `\r\n`. Cada comando tiene **una** respuesta, menos `FREQ?` sin
canal, que da 4 líneas. Los mensajes que empiezan con `!` llegan solos, sin pedirlos (`!FIN`, `!WARN`, `!ALM`).

| Grupo | Comandos |
|---|---|
| General | `*IDN?` `*RST` `HELP?` `STAT?` `ALM?` `ALM:CLR` |
| Medición | `START [lista]` `STOP` `CLR` `GATE <ms> [lista]` `GATE:DEL <ms>` `GATE:WARN <ms>` `GATE:MAN <ms>` |
| Lectura | `COUNT? [n]` `FINAL? [n]` |
| Frecuencia | `FREQ? [n]` `FREQ:GATE <ms>` |
| Canales | `CH:SRC <n> <0..11>` `CH:EDGE <n> <R\|F\|B\|O>` `CH:FILT <n> <0..255>` `CH? <n>` |

Errores: `ERR 1` comando desconocido, `ERR 2` argumento inválido, `ERR 3` no permitido en modo manual,
`ERR 4` ocupado, `ERR 5` línea demasiado larga.

**Fuentes por defecto (v1.3):** CH1 = 1 (BNC1, 5 V), CH2 = 3 (BNC2, 5 V), CH3 = 6, CH4 = 10.

Prueba rápida desde la PC:

```bash
python -I herramientas/cliente_contador.py --puerto COM5                    # modo interactivo
python -I herramientas/cliente_contador.py --puerto COM5 --lista "*IDN?" "STAT?"
```

Para hacer un programa propio (C#, .NET) está la guía completa, con una clase de ejemplo:
**[docs/guia_programa_csharp.md](docs/guia_programa_csharp.md)**. Su sección §0 lista los cambios del firmware que
afectan al programa.

---

## 5. Modo manual, LCD y LED

- **Selector en MANUAL:** el botón **INICIO** empieza una medición (libre, o de `GATE:MAN` ms) y **FINAL** la cierra.
  La UART solo puede consultar.
- **RESET:** con una pulsación corta borra la medición. Con una pulsación larga reinicia todo y prueba los LED.
- **LCD 1602** (I2C, dirección 0x27). Se actualiza cada 200 ms y cambia de canal cada 2 s:

  ```
  ┌────────────────┐
  │MAN CONT 12345.6│   modo · estado · tiempo en s
  │C1=    123456789│   canal · cuenta
  └────────────────┘
  ```

| LED | Encendido | Parpadeo |
|---|---|---|
| CONTANDO | contando | 4 Hz esperando el retardo (ARM) |
| SIN CONTAR | en reposo | 1 Hz con la medición terminada |
| ERROR | — | 2 Hz con alarma; destello con `ERR` |
| MANUAL | modo manual | |

---

## 6. Pines

| Señal | Pin | Señal | Pin |
|---|---|---|---|
| Reloj 50 MHz | 17 | UART TX → PC | 24 |
| BNC1 5 V (fuente 1) | 104 | UART RX ← PC | 30 |
| BNC1 3,3 V (fuente 0) | 99 | LCD SDA / SCL | 44 / 47 |
| BNC2 5 V (fuente 3) | 101 | LED CONTANDO / ERROR / SIN CONTAR / MANUAL | 53 / 57 / 59 / 63 |
| BNC2 3,3 V (fuente 2) | 96 | Botones INICIO / FINAL / RESET | 67 / 64 / 60 |
| RJ3 (fuentes 4–7) | 93, 91, 89, 87 | Selector MANUAL/AUTO | 70 |
| RJ4 (fuentes 8–11) | 79, 75, 73, 74 | | |

La tabla completa, con notas del esquemático, está en [docs/especificacion.md §4](docs/especificacion.md).

---

## 7. Estructura del repositorio

```
├── rtl/                 Verilog del contador (contador_top.v es el top)
│   └── gen/             tablas generadas por herramientas/generar_tablas.py (no editar)
├── sim/                 bancos de prueba autoverificables (ModelSim) y correr_todo.sh
├── quartus/             proyecto Quartus II 13.0 (.qpf, .qsf, .sdc)
│   └── output_files/    archivos para programar: .sof (JTAG), .pof (AS / EPCS4), .jic (JTAG indirecto)
├── herramientas/        cliente de PC en Python y generador de tablas
├── prueba_leds/         pruebas pequeñas de la placa: LED,
├── prueba_botones/      botones,
├── prueba_uart/         UART
├── prueba_lcd/          y LCD I2C
├── imagenes/            capturas de osciloscopio de la señal de entrada
├── docs/
│   ├── especificacion.md        contrato del diseño: pines, interfaces, protocolo
│   ├── guia_programa_csharp.md  guía para el programa de PC en C#
│   ├── analisis_senal_entrada.md  análisis del ruido de las entradas
│   ├── seguimiento.md           bitácora de pruebas y decisiones
│   └── latex/                   documento del proyecto de grado (contador.pdf)
└── .claude/             agentes y skills usados para el desarrollo con Claude Code
```

---

## 8. Compilar, simular y programar

Herramientas: **Quartus II 13.0 Web Edition** (es la última versión con Cyclone II), ModelSim-Altera
Starter y Python 3 con `pyserial`.

```bash
# 1. Tablas del intérprete (solo si cambian comandos o textos)
python -I herramientas/generar_tablas.py

# 2. Simulación (todos los bancos imprimen RESULTADO: PASA / FALLA)
bash sim/correr_todo.sh

# 3. Compilación
cd quartus && quartus_sh --flow compile contador_ibmetro

# 4a. Programar la FPGA (se borra al apagar) — cable en el conector JTAG
quartus_pgm -c USB-Blaster -m JTAG -o "p;output_files/contador_ibmetro.sof"

# 4b. Grabar permanente en la EPCS4 — cable en el conector AS
quartus_pgm -c USB-Blaster -m AS -o "pv;output_files/contador_ibmetro.pof"
```

En Windows 11, el driver del USB-Blaster que trae Quartus 13.0 está bloqueado. Hay que usar el de Quartus Prime
Programmer 23.1 o posterior (detalles en el apéndice del documento LaTeX).

---

## 9. Señal de entrada y ruido

Capturas de la señal que entra a los BNC (osciloscopio Tektronix):

| BNC, ~1,08 kHz | BNC, ~1,17 kHz |
|---|---|
| ![Señal de entrada 1](imagenes/TEK00057.PNG) | ![Señal de entrada 2](imagenes/TEK00058.PNG) |

Es un tren de pulsos de 0 a 5,5 V con picos de ruido en el nivel alto (máximo 6,24 a 6,56 V) y un subpico de −0,64 V.
El análisis y las recomendaciones están en **[docs/analisis_senal_entrada.md](docs/analisis_senal_entrada.md)**.

---

## 10. Documentación

- [Especificación del diseño](docs/especificacion.md): pines, módulos, protocolo y cambios por versión.
- [Guía para el programa en C#](docs/guia_programa_csharp.md).
- [Bitácora de pruebas](docs/seguimiento.md).
- [Documento del proyecto de grado (PDF)](docs/latex/contador.pdf).

Referencias: manuales del Tektronix FCA3000/FCA3100 y de NI X Series (no se incluyen en el repositorio por derechos de autor).
