# Especificación del contador de pulsos IBMETRO (FPGA EP2C5T144C8)

Versión 1.0 · 2026-12-22. Esta especificación es la fuente única de verdad. Si un agente
necesita cambiarla, lo propone al `jefe-proyecto` y este la actualiza; nadie la cambia por su cuenta.

## 1. Objetivos

1. Contar a la vez los pulsos de hasta 8 canales, con todos los contadores en el mismo reloj.
2. Consultar por UART un conteo **coherente**: todos los canales leídos en el mismo ciclo de reloj,
   con la marca de tiempo de ese ciclo. El valor no está adelantado ni atrasado respecto al instante
   de la consulta.
3. Conteo por tiempo (compuerta, *gate*): abre y cierra la compuerta de los canales elegidos en el mismo
   ciclo. La duración es exacta en ciclos de reloj. Al cerrar envía solo el conteo final exacto, y
   opcionalmente un aviso antes de terminar.
4. Frecuencia por conteo recíproco sincronizado con la entrada, como el FCA3000.
5. Estado y alarmas en los LED. Modo manual con los botones. LCD 1602 por I2C con estado, tiempo y conteo (§11.9).

## 2. Técnica de sincronización (resumen; el detalle va en la documentación LaTeX)

- **Un solo dominio de reloj**: `clk` = 100 MHz del PLL (50 MHz × 2). Todos los contadores,
  registros y la UART usan ese reloj. No hay cruces entre dominios fuera de las entradas.
- **Sincronizador de 2 flip-flops** en cada entrada asíncrona (pulsos, RX, botones). Después hay un
  **filtro digital** opcional de N muestras iguales (como el filtro PFI del NI X Series) y un
  **detector de flanco** que da un pulso de 1 ciclo. El contador suma en el 3.er flanco de reloj
  después del cambio en la entrada (mismo esquema que el "100 MHz Source Mode" del NI). La latencia
  es fija y la misma en todos los canales, así que no cambia la coherencia entre canales.
- **Captura coherente (*snapshot*)**: un pulso `snap` de 1 ciclo copia en el mismo flanco los
  8 contadores y el contador de tiempo transcurrido a registros sombra. La UART lee los registros
  sombra, que no cambian mientras se transmite. El `snap` se da en el ciclo en que llega el fin de
  línea de **cualquier** comando, así que el instante de la medición queda fijado por el comando.
- **Compuerta exacta**: el temporizador de la compuerta cuenta ciclos. El preescalador de 1 ms se
  pone en cero en el ciclo de apertura. En el ciclo de cierre se deshabilitan los contadores y
  se copian a los registros finales (`fin`) en ese mismo flanco. La latencia de la UART no influye.
- **Frecuencia recíproca**: una ventana global de `FREQ:GATE` ms. En cada canal la medición empieza en
  el primer flanco de la ventana y termina en el último. Se guardan N (periodos completos) y M (ciclos
  de reloj entre el primer y el último flanco). f = N·f_clk / M. Todos los canales se cierran en el
  mismo tick de ventana.

## 3. Reloj, reset, parámetros

| Parámetro | Valor |
|---|---|
| `CLK_HZ` | 100_000_000 |
| `NUM_CH` | 8 |
| `CNT_W` (contador) | 40 bits |
| `T_W` (tiempo transcurrido, ciclos) | 48 bits |
| `FRQ_W` (N y M) | 32 bits |
| Baudios | 115200 8N1 (parámetro `BAUD`) |

Reset interno `rst` síncrono, activo alto. Se activa con `pll_locked = 0` o con el botón RESET
mantenido 2 s. La pulsación corta de RESET solo borra los contadores.

## 4. Pines (EP2C5T144C8, 3.3-V LVTTL)

| Señal top | Pin | Notas |
|---|---|---|
| `clk50_i` | 17 | Oscilador de 50 MHz de la placa |
| `in_i[0]` IN1_3V3 | 99 | BNC1 vía R22 (0 Ω) |
| `in_i[1]` IN1_5V | 104 | BNC1 vía R25 y desplazador 2N7002 (Q11) |
| `in_i[2]` IN2_3V3 | 96 | BNC2 vía R23 |
| `in_i[3]` IN2_5V | 101 | BNC2 vía R26 y Q2 |
| `in_i[4]` S++3 | 93 | RJ3 |
| `in_i[5]` S--3 | 91 | RJ3 |
| `in_i[6]` S_DIF3 | 89 | RJ3 |
| `in_i[7]` S_DIF_REG3 | 87 | RJ3 |
| `in_i[8]` S++4 | 79 | RJ4 |
| `in_i[9]` S--4 | 75 | RJ4 |
| `in_i[10]` S_DIF4 | 73 | RJ4. **Riesgo**: la placa mínima marca "RST/73"; verificar |
| `in_i[11]` S_DIF_REG4 | 74 | RJ4 |
| `uart_tx_pc_o` | 24 | Red TX1 → Q10 → pin 20 "RX" del módulo FT232RL (entrada del FT232). Revisado en la hoja 4 por `integrador-quartus`. Si no responde, intercambiar 24↔30 en el .qsf |
| `uart_rx_pc_i` | 30 | Red RX1 ← Q14 ← pin 21 "TX" del módulo FT232RL (salida del FT232) |
| `uart_tx_esp_o` | 28 | J23-3 → ESP32 (copia de TX) |
| `uart_rx_esp_i` | 31 | J23-4 ← ESP32. Se combina con AND con RX de la PC (las dos líneas están en 1 en reposo) |
| `led_contando_n` | 53 | Activo en bajo |
| `led_error_n` | 57 | Activo en bajo |
| `led_sin_contar_n` | 59 | Activo en bajo |
| `led_manual_n` | 63 | Activo en bajo |
| `led_auto_n` | 65 | Activo en bajo |
| `sw_selector_i` | 70 | Selector manual/auto. Nivel de "manual" = parámetro `SEL_MANUAL_NIVEL` (por defecto 0, verificar en placa) |
| `btn_inicio_n` | 67 | Activo en bajo, pull-up de 4.7 kΩ |
| `btn_final_n` | 64 | Activo en bajo |
| `btn_reset_n` | 60 | Activo en bajo |
| `lcd_sda_io`, `lcd_scl_io` | 44, 47 | LCD 1602 I2C (PCF8574 en 0x27), colector abierto (§11.9) |

Los pines sin usar se configuran como entradas en tres estados en el .qsf.

## 5. Arquitectura (módulos en `rtl/`)

```
contador_top
├── pll_sys            50→100 MHz (altpll); con `SIMULACION` pasa el reloj directo
├── reset_sys          reset síncrono a partir de locked y del botón de reset largo
├── nucleo_medicion    todo lo que mide (ver interfaz §6)
│   ├── entrada_canal ×8   mux de fuente (12:1) + sincronizador 2FF + filtro N + flanco R/F/B
│   ├── canal_contador ×8  contador 40 b + sombra (snap) + final (fin) + desborde
│   ├── medidor_frec ×8    recíproco: N, M
│   ├── temporizador_gate  retardo, compuerta en ms exacta, aviso, tiempo transcurrido 48 b
│   ├── control_conteo     FSM IDLE/ARM/CONT/FIN; órdenes de UART y botones
│   └── botones            antirrebote 20 ms + flancos + pulsación larga
├── interprete_uart    (ver interfaz §7)
│   ├── uart_rx (16× sobremuestreo, voto mayoritario), uart_tx, fifo_tx (512 B, M4K)
│   ├── analizador de líneas en flujo (hash de palabra clave, argumentos)
│   ├── impresor: textos en ROM M4K, números con bin2bcd_seq (64 b → 20 dígitos)
│   └── mul_div_seq        Q = (A·B + D/2) / D secuencial (A 48 b, B 40 b, D 40 b)
└── leds_estado        patrones de LED
```

Tablas generadas: `herramientas/generar_tablas.py` produce `rtl/gen/comandos.vh` (hash de 24 bits
y longitud de cada comando, y comprueba que no haya colisiones) y `rtl/gen/textos.hex` /
`rtl/gen/textos.vh` (ROM de cadenas). Hash: `h = rotl5(h) ^ c` en 24 bits, h0 = 0, c en mayúsculas.

## 6. Interfaz de `nucleo_medicion`

Todas las órdenes `cmd_*` son pulsos de 1 ciclo. Los buses por canal se empaquetan con el canal 0
en los bits bajos.

| Puerto | Dir | Ancho | Significado |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `in_i` | in | 12 | Entradas físicas (asíncronas) |
| `sw_selector_i`, `btn_inicio_n`, `btn_final_n`, `btn_reset_n` | in | 1 | Asíncronas |
| `cmd_start` | in | 1 | Conteo libre de `cmd_mask` |
| `cmd_gate` | in | 1 | Conteo por tiempo `gate_ms` de `cmd_mask` (con retardo `gate_dly_ms`) |
| `cmd_stop` | in | 1 | Cierra la compuerta y copia a `fin` |
| `cmd_clr` | in | 1 | Pone en cero los contadores, el tiempo y `fin`; estado IDLE |
| `cmd_mask` | in | 8 | Canales que participan |
| `gate_ms`, `gate_dly_ms`, `warn_ms`, `freq_gate_ms`, `man_gate_ms` | in | 32 c/u | Configuración (`man_gate_ms`=0: manual libre) |
| `cfg_src` | in | 8×4 | Fuente por canal (índice 0..11 de `in_i`) |
| `cfg_edge` | in | 8×2 | 01 subida, 10 bajada, 11 ambos, 00 desactivado |
| `cfg_filt` | in | 8×8 | N muestras del filtro (0 = sin filtro) |
| `snap` | in | 1 | Captura coherente |
| `alm_clr` | in | 1 | Borra alarmas del núcleo |
| `estado` | out | 2 | 0 IDLE, 1 ARM, 2 CONT, 3 FIN |
| `modo_manual` | out | 1 | Selector filtrado |
| `mask_activa` | out | 8 | Canales en la medición actual |
| `cnt_snap` | out | 8×40 | Conteos capturados por `snap` |
| `t_snap` | out | 48 | Ciclos transcurridos con la compuerta abierta, capturados por `snap` |
| `cnt_fin`, `t_fin` | out | 8×40, 48 | Valores finales de la última medición |
| `rest_ms_snap` | out | 32 | ms que faltan (capturado por `snap`; 0 si es libre) |
| `frq_n`, `frq_m` | out | 8×32 c/u | Última ventana de frecuencia completa (coherente) |
| `frq_ok` | out | 8 | 1 si el canal tuvo ≥2 flancos en la ventana |
| `evt_fin` | out | 1 | Pulso: terminó una medición (por tiempo, STOP o botón FINAL) |
| `evt_warn` | out | 1 | Pulso: faltan `warn_ms` |
| `evt_modo` | out | 1 | Pulso: cambió el selector |
| `alm_nucleo` | out | 8 | [0] desborde de contador, [1] pérdida de señal (canal activo sin flancos en una ventana de frecuencia mientras cuenta), [5] desenganche del PLL; el resto en 0. Se mantienen hasta `alm_clr` |

Reglas de `control_conteo`:
- En modo manual se ignoran `cmd_start/gate/stop/clr` (el intérprete ya responde ERR 3).
  INICIO arranca con la máscara vigente: por tiempo si `man_gate_ms` > 0, libre si es 0.
  FINAL detiene. RESET corto equivale a CLR.
- Con `estado` CONT o ARM, `cmd_start`/`cmd_gate` se ignoran (el intérprete responde ERR 4).
- Una medición nueva parte de cero (borra los contadores al abrir la compuerta).

## 7. Interfaz de `interprete_uart`

| Puerto | Dir | Notas |
|---|---|---|
| `clk`, `rst`, `rx_i`, `tx_o` | | `rx_i` ya combinada con AND en el top |
| todas las salidas `cmd_*`, `cmd_mask`, configuraciones, `snap`, `alm_clr` | out | Hacia el núcleo. Valores por defecto en §8 |
| todas las salidas de estado y medición del núcleo | in | |
| `alm_uart` | out | 8 bits: [2] error de trama/desborde RX, [3] comando inválido, [4] FIFO TX llena |
| `actividad` | out | Pulso por cada línea recibida (parpadeo del LED AUTO) |

## 8. Protocolo UART

ASCII, 115200 8N1. Una línea por comando, terminada en CR, LF o CRLF (las líneas vacías se ignoran).
No distingue mayúsculas de minúsculas. Línea máxima de 63 caracteres. Los argumentos se separan
con espacios. **Lista de canales**: dígitos 1–8 separados por comas (`1,3,8`); si se omite, se usa
la máscara vigente (por defecto, los 8). Números en decimal, 32 bits sin signo.

Respuestas terminadas en CRLF. Las órdenes devuelven `OK`. Los errores devuelven `ERR <n>`:
1 comando desconocido, 2 argumento inválido, 3 no permitido en modo manual,
4 ocupado (ya hay una medición), 5 línea demasiado larga.

Formato de números: tiempo `T` en segundos con 9 decimales (`T=1.000000000`); frecuencia en Hz con
3 decimales; conteos en decimal sin ceros a la izquierda.

| Comando | Respuesta | Efecto |
|---|---|---|
| `*IDN?` | `IBMETRO,CONTADOR-FPGA,EP2C5T144,1.0` | |
| `*RST` | `OK` | Configuración por defecto, STOP y CLR |
| `HELP?` | Una línea con los comandos | |
| `STAT?` | `STAT EST=<IDLE\|ARM\|CONT\|FIN> MODO=<AUTO\|MAN> CH=<lista> T=<s> REST=<ms> ALM=<8 bits>` | |
| `START [lista]` | `OK` | Conteo libre |
| `STOP` | `OK` | Termina; genera `!FIN` |
| `CLR` | `OK` | |
| `GATE <ms> [lista]` | `OK` | Conteo durante `ms` (1..4294967295) |
| `GATE:DEL <ms>` | `OK` | Retardo antes de abrir (por defecto 0) |
| `GATE:WARN <ms>` | `OK` | Aviso `!WARN` cuando faltan `ms` (0 = apagado, por defecto) |
| `GATE:MAN <ms>` | `OK` | Duración del conteo con botón (0 = libre, por defecto) |
| `COUNT? [n]` | `CNT T=<s> C1=<n> … C8=<n>` (o solo `Cn=`) | Captura coherente al recibir la línea |
| `FINAL? [n]` | `FIN T=<s> C1=<n> … C8=<n>` | Valores de la última medición cerrada |
| `FREQ? [n]` | una línea por canal: `FRQ<n>=<Hz.mmm> N=<n> M=<ciclos>` (`FRQ<n>=NAN` si no hubo 2 flancos) | |
| `FREQ:GATE <ms>` | `OK` | Ventana de frecuencia (1..40000, por defecto 1000) |
| `CH:EDGE <n> <R\|F\|B\|O>` | `OK` | Flanco: subida, bajada, ambos, apagado (por defecto R) |
| `CH:SRC <n> <0..11>` | `OK` | Fuente física (§4) |
| `CH:FILT <n> <0..255>` | `OK` | Filtro en ciclos de 10 ns (por defecto 0) |
| `CH? <n>` | `CH<n> SRC=<i> EDGE=<R\|F\|B\|O> FILT=<n>` | |
| `ALM?` | `ALM <b7…b0>` | |
| `ALM:CLR` | `OK` | |

Fuentes por defecto (desde la v1.3, §11.10): CH1=1, CH2=3, CH3=6, CH4=10, CH5=1, CH6=3, CH7=7, CH8=11.

Mensajes espontáneos (empiezan con `!`):
- `!WARN REST=<ms>`, cuando faltan `GATE:WARN` ms.
- `!FIN T=<s> C1=<n> … C8=<n>`, al cerrar cualquier medición (mismo formato que `FINAL?`).
- `!ALM <b7…b0>`, cuando aparece un bit de alarma nuevo.
- `!MODO <AUTO|MAN>`, cuando cambia el selector.

Un mensaje espontáneo nunca corta una respuesta: se encola y sale después.

## 9. LED (activos en bajo)

| LED | Encendido | Parpadeo |
|---|---|---|
| CONTANDO | Estado CONT | 4 Hz en ARM |
| SIN CONTAR | Estado IDLE | 1 Hz en FIN |
| ERROR | — | 2 Hz con cualquier alarma activa; destello de 200 ms con ERR de comando |
| MANUAL | Modo manual | |
| AUTOMATICO | Modo automático | Se apaga 50 ms con cada línea recibida |

Al encender (reset), los 5 LED se encienden 300 ms como prueba de lámparas.

## 10. Verificación mínima

- Simulación con ModelSim ASE (`sim/`) por módulo y del sistema completo: conteo coherente con
  entradas de distinta frecuencia, compuerta exacta (conteo = f·t ± 0 para una entrada en fase),
  frecuencia recíproca, todos los comandos y errores, modo manual.
- Compilación con Quartus 13.0: sin errores, timing cumplido a 100 MHz, uso de LE informado.

## 11. Cambios de la versión 1.1 (2026-12-22, por área: la v1.0 ocupaba 173 % de LE)

Estas reglas mandan sobre las secciones anteriores.

1. **`NUM_CH` = 4 por defecto** (parámetro que se propaga desde `contador_top`). Un canal por conector físico.
   Cada canal elige su pin con `CH:SRC`. Fuentes por defecto: CH1=1 (BNC1 5 V), CH2=3 (BNC2 5 V) desde la v1.3 (§11.10),
   CH3=6 (S_DIF3), CH4=10 (S_DIF4). Las máscaras y `frq_ok` siguen teniendo 8 bits; los bits ≥ `NUM_CH`
   valen 0. Las listas de canales y `n` aceptan 1..`NUM_CH`; otro valor da `ERR 2`. `COUNT?`, `FINAL?`,
   `!FIN` y `FREQ?` imprimen C1..C`NUM_CH`. Los canales fuera de la máscara de la medición informan 0.
2. **Puerto de lectura** del núcleo en lugar de `cnt_snap`, `cnt_fin`, `frq_n` y `frq_m`:
   - entradas `rd_canal[2:0]` y `rd_campo[1:0]` (0 = snap, 1 = fin, 2 = N, 3 = M);
   - salida `rd_dato[39:0]` registrada, válida **1 ciclo después** de poner la dirección (N y M en los bits bajos).
   Siguen siendo puertos directos: `t_snap`, `t_fin`, `rest_ms_snap`, `frq_ok`, `estado`, `modo_manual`,
   `mask_activa`, los eventos y las alarmas. Mientras se imprime una respuesta, el intérprete no da `snap`
   y `fin` no cambia salvo que cierre otra medición.
3. **Límites**: `GATE` 1..2 592 000 000 ms (30 días; el tiempo de 48 bits a 10 ns llega a 32,6 días),
   y `GATE:DEL` igual. `FREQ:GATE` 1..40000 ms (M es de 32 bits: 2^32 ciclos a 100 MHz = 42,9 s). Fuera de rango: `ERR 2`.
4. **Desviaciones aceptadas** de los informes de los agentes (quedan como norma):
   - `nucleo_medicion` tiene la entrada `pll_locked`; la pulsación larga de RESET la detecta `reset_sys`.
   - `GATE:DEL` solo se aplica a `GATE`.
   - `STOP` en ARM pasa a FIN con conteo 0 y envía `!FIN`; `CLR` cancela la medición sin `!FIN`.
   - Si `warn_ms` ≥ duración, `!WARN` sale al abrir la compuerta.
   - FIFO RX de 512 B en el intérprete; `snap` con latencia fija de 5 ciclos tras el bit de parada del fin de línea.
   - Orden de errores 5, 1, 2, 3, 4. `FRQn=NAN` sin `N=` ni `M=`. `gate_ms` por defecto 1000.
     `*RST` no borra alarmas. Prioridad de los espontáneos: WARN, FIN, ALM, MODO.
5. **Meta de área**: ≤ 85 % de LE del EP2C5 y timing cumplido a 100 MHz.
6. **Cambio de configuración de frecuencia**: cambiar `FREQ:GATE`, `CH:SRC`, `CH:EDGE` o `CH:FILT` descarta la
   ventana de frecuencia en curso en todos los canales a la vez. La ventana nueva dura de `FREQ:GATE` a
   `FREQ:GATE`+1 ms. `FREQ?` devuelve la ventana anterior hasta que cierra la nueva. La ventana descartada no genera alarma.
7. **`CLK_HZ` debe ser una potencia de 10**. `contador_top` deriva `T_MUL10` y `F_MUL10` de ese valor; otro valor
   da un error de elaboración.

### 11.8 Cambios tras la prueba en placa (2026-12-22, aprobados por el usuario)

- **LED AUTO (pin 65) descartado**: el pin 65 de la placa mínima está dañado (en modo diodo marca 0,6 V
  con la FPGA puesta; sin ella el LED enciende). `contador_top` tiene `USAR_LED_AUTO = 0`: el pin queda en
  alta impedancia. El modo se ve solo en el LED MANUAL (encendido = manual, apagado = automático).
- **ESP32 descartado por ahora**: `USAR_ESP32 = 0`. La RX usa solo la línea de la PC (pin 30) y la TX al
  ESP32 (pin 28) queda en alta impedancia. Sin ESP32, el pin 31 flotaba en 0 y la AND bloqueaba la RX.
- Pull-up débil interna en `uart_rx_pc_i` y `uart_rx_esp_i`.
- Confirmado en placa: TX a la PC = pin 24, RX de la PC = pin 30. Los BNC están configurados para 5 V:
  BNC1 entra por la fuente 1 (pin 104) y BNC2 por la fuente 3 (pin 101). Hay que usar `CH:SRC n 1` o `CH:SRC n 3`.
- Los bancos de prueba instancian `USAR_LED_AUTO = 1` y `USAR_ESP32 = 1` para seguir verificando esa lógica.

### 11.9 LCD 1602 por I2C (v1.2, 2026-12-22; el usuario delegó el diseño al jefe de proyecto)

Probado en la placa con `prueba_lcd/`: PCF8574 en **0x27**, mapeo P0=RS P1=RW P2=EN P3=luz P4..P7=D4..D7,
SDA = pin 44 y SCL = pin 47 en colector abierto (la placa tiene pull-up de 10 kΩ y desplazador 2N7002).

**Contenido** (se refresca cada 200 ms; se usa en los dos modos, pensado sobre todo para el modo manual):

```
MAN CONT 12345.6      línea 1: modo (MAN/AUT), estado (IDLE/ARM /CONT/FIN ), tiempo en s
C1=    123456789    línea 2: canal y conteo, 13 dígitos alineados a la derecha (2^40 cabe)
```

- El tiempo es `t_snap`. Hasta 99999,9 s se muestra con 1 decimal (`nnnnn.n`); desde 100000 s, en segundos
  enteros con 7 dígitos (`nnnnnnn`). Los ceros a la izquierda se cambian por espacios.
- La línea 2 recorre los canales de `mask_activa` y cambia de canal cada 2 s. Si la máscara está vacía, muestra C1.
- El conteo es el campo `snap` del puerto de lectura. En FIN, los contadores están detenidos y se ve el conteo final.

**Coherencia y arbitraje** (sin tocar la coherencia de la UART):

- `interprete_uart` saca una salida nueva, `ocupado`, en 1 desde el fin de línea de un comando hasta que termina
  de leer el puerto de lectura para su respuesta.
- `lcd_estado` pide un `snap` propio (`lcd_snap`) solo con `ocupado = 0`. En el top:
  `snap = snap_uart | lcd_snap`.
- Mientras `ocupado = 0`, el LCD usa `rd_canal` y `rd_campo` (mux en el top). Si `ocupado` sube a mitad de
  una lectura del LCD, el LCD la descarta y la repite en el siguiente refresco.
- El `snap` del intérprete sigue saliendo con latencia fija de 5 ciclos tras el bit de parada (§11.4).
- Las respuestas de la UART no cambian.

**Implementación:**

- Módulo nuevo `rtl/lcd_estado.v`: maestro I2C (sale de `prueba_lcd/`, unos 100 kHz con el divisor derivado de
  CLK_HZ), secuenciador del HD44780 y conversión binario a BCD secuencial y dedicada (48 bits; `t_snap`
  en ciclos, la coma decimal se ubica en la posición log10(CLK_HZ)).
- Parámetros nuevos en `contador_top`:
  - `USAR_LCD = 1`: con 0, los pines 44 y 47 quedan en alta impedancia como antes.
  - `LCD_ADDR = 7'h27`.
- Si el LCD no responde (NACK), se reintenta la inicialización cada 1 s. No hay alarma y el resto sigue igual.
- Objetivo: área ≤ 95 % de LE y timing a 100 MHz.

**Implementado** (v1.2; desviaciones aceptadas por el jefe de proyecto):

- `ocupado = cmd_pend | (e_st != E_IDLE)`. Vale 1 desde el snap del comando hasta el fin de la respuesta, e
  incluye los mensajes espontáneos (`!FIN` también lee el puerto de lectura).
- Si `ocupado` interrumpe una lectura del LCD, el LCD pide otro snap en cuanto `ocupado` baja, sin esperar al
  refresco siguiente.
- El tiempo se trunca a 1 decimal. Si el canal mostrado sale de `mask_activa`, se salta al siguiente enseguida.
- Esperas de arranque: 60 ms; 6/2/2/2 ms en la secuencia 3,3,3,2; 3 ms después de borrar. Un NACK reinicia el arranque.
- Área: el LCD ocupa 495 LE. Total 4270 LE (93 %), 9 M4K. Fmax 110,18 MHz (holgura de setup +0,924 ns en el modelo lento).
- Verificado en `tb_sistema`, caso m: texto de la pantalla, arbitraje con snaps a −3..+6 ciclos, estrés de
  COUNT? y recuperación tras un NACK.

### 11.10 Fuentes por defecto en los BNC de 5 V (v1.3, 2026-12-23, aprobado por el usuario)

- Problema: tras grabar la EPCS, la placa arranca sola y vuelve a CH1=0 y CH2=2 (rutas de 3,3 V). Las señales
  entran por las rutas de 5 V, así que no contaba nada hasta enviar `CH:SRC` por la UART. En modo manual no hay
  forma de cambiarlo.
- Cambio: `SRC_DEF` de `interprete_uart` pasa de `32'hB731A620` a `32'hB731A631`. Desde ahora, al encender,
  con el reset largo y con `*RST`: **CH1 = fuente 1 (BNC1, 5 V)** y **CH2 = fuente 3 (BNC2, 5 V)**. CH3=6 y CH4=10
  no cambian. El modo manual y el automático usan el mismo registro, así que los dos quedan bien.
- `CH:SRC` sigue funcionando igual para elegir otras entradas. Esa elección se pierde al apagar.
- Bancos: `tb_sistema` intercambia los estímulos de las fuentes 0↔1 y 2↔3, para que los canales por defecto
  reciban las mismas señales que antes; `tb_interprete` comprueba el nuevo `SRC_DEF`.
