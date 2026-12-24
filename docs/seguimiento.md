# Seguimiento del proyecto (bitácora del jefe de proyecto)

## 2026-12-22 · Pedido inicial del usuario

Pedido: contador de pulsos multicanal en la FPGA del PCB IBMETRO, con la calidad de los equipos de
los manuales (Tektronix FCA3000, NI X Series), protocolo UART con un juego completo de comandos,
conteo simultáneo coherente (captura sin adelanto ni atraso), conteo por tiempo con aviso y envío
automático del conteo final, frecuencia, comando de estado, estado y alarmas en los LED, modo manual
con botones, y el LCD para después. También el equipo de agentes, los skills, la documentación en
LaTeX y un jefe de proyecto.

Hecho:
- Revisión de los manuales, el esquemático (4 hojas) y los proyectos anteriores (`codigoFinal`,
  `codigo_nuevo_sincrono`, `PruebaJTAG`, `pruebaPLL`, notas del ESP32).
- Especificación v1.0 en `docs/especificacion.md`.
- Agentes en `.claude/agents/` y skills en `.claude/skills/`.

Problemas encontrados en el código anterior (`codigoFinal`), que el diseño nuevo evita:
- `uart_tx` tenía el reloj conectado a la señal de reset (`.clk_i(reset_i || reset_pulse)`).
- `frecuencimetro` se instanciaba con `CLK_FREQ(1000)` con un reloj de 50 MHz, y truncaba el producto a
  32 bits (`prod[31:0]`).
- El temporizador contaba con un tick de 1 Hz que no estaba alineado con el arranque: hasta 1 s de error.
- El `.qsf` apuntaba a `EP2C35F672C6` (DE2) y no a la `EP2C5T144C8` de la placa.
- No había captura coherente: cada canal se convertía a ASCII en tiempos distintos.

Supuestos que hay que confirmar en la placa:
- RX de la FPGA en el pin 24 y TX en el pin 30 (si no responde, intercambiar).
- Nivel del selector que significa "manual" (`SEL_MANUAL_NIVEL` = 0 por defecto).
- Pin 73 (S_DIF4): la placa mínima lo marca como RST.

Pendiente: RTL, simulación, Quartus, documentación LaTeX.

## 2026-12-22 · Entrega del disenador-rtl (nucleo y top)

- 11 archivos en `rtl/` y `sim/tb_humo_nucleo.v`. Compilan en ModelSim sin avisos. El humo pasa:
  compuerta exacta, snap coherente, frecuencia reciproca, ARM/START/STOP/CLR, !WARN.
- Desviaciones que hay que llevar a la especificacion (para aprobar):
  - puerto extra `pll_locked` en el nucleo;
  - la pulsacion larga de RESET se detecta en `reset_sys`;
  - GATE:DEL solo se aplica a GATE;
  - STOP en ARM pasa a FIN con conteo 0 y envia !FIN; CLR durante la medicion la cancela sin !FIN;
  - FREQ:GATE maximo 65535 ms (la especificacion decia 40000);
  - si warn_ms >= duracion, !WARN sale al abrir la compuerta.
- Estimacion: unos 2900 LE (nucleo y LED). Quedan unos 1700 para el interprete: margen justo.

## 2026-12-22 · Primera compilación: no cabe (173 % de LE)

- Integrador: proyecto Quartus listo. Pines revisados contra el esquemático: **UART de la PC
  corregido, TX = 24 y RX = 30** (TX1 va al pin "RX" del FT232). Síntesis sin errores, pero el ajuste
  falla: 7967 LE de 4608. El intérprete ocupa unos 3975 (los muxes de los buses anchos y mul_div_seq)
  y el núcleo unos 3212.
- Protocolo: intérprete, tablas, cliente de PC y tb_interprete (**PASA**). 3 M4K.
- Documentador: PDF de 37 páginas sin avisos. 25 \pendiente (arquitectura, verificación, resultados).
- Decisión del jefe (especificación v1.1, §11): 4 canales lógicos (uno por conector) con NUM_CH
  parametrizable, puerto de lectura multiplexado, aritmética de 1 bit por ciclo, límites de GATE
  (30 días) y FREQ:GATE (65535 ms). Desviaciones de los agentes aceptadas.
- Repartido: disenador-rtl (núcleo ≤ 1900 LE) y protocolo-uart (intérprete ≤ 1900 LE), en paralelo.

## 2026-12-22 · Área corregida: 3635 LE (79 %)

- Intérprete: 1847 LE (antes 3369); microprograma y tabla de comandos en M4K; tb_interprete PASA (60 comprobaciones).
- Núcleo y LED: 1891 LE; finales y N/M en M4K; tb_humo_nucleo PASA.
- Desviaciones nuevas aceptadas por el jefe: el contador suma en el 4.º flanco de reloj (igual en todos los canales);
  la compuerta abre 1 ciclo después de la orden (la duración sigue exacta); `evt_fin` unos 7 ciclos después del
  cierre; REST en ARM = retardo que falta; GATE:DEL 0..2592000000 (0 = sin retardo); base de 1 ms compartida;
  números de hasta 16 dígitos.
- Pendiente: timing a 100 MHz (rd_dato M4K→intérprete -4,8 ns; src_r→entrada_canal unos -1 ns, que se
  resuelve con false path de configuración estática). Lo tiene protocolo-uart; verificador-sim hace tb_sistema.

## 2026-12-22 · Timing cerrado (en la copia del scratchpad)

- protocolo-uart: RD_LAT=2, salidas de M4K registradas y comparaciones registradas. Setup lento +0,874 ns,
  hold +0,215 ns, Fmax 109,6 MHz, 3668 LE (80 %). tb_interprete y tb_humo_nucleo PASAN.
- Desviación aceptada: `snap` sale 5 ciclos (no 4) después del bit de parada del fin de línea; la latencia sigue fija.
- En curso: integrador-quartus (false paths en el .sdc real y compilación del proyecto real) y verificador-sim (tb_sistema).

## 2026-12-22 · Compilación real correcta

- quartus/contador_ibmetro: sin errores ni avisos críticos. 3681 LE (80 %), 9 M4K, 28 pines, 1 PLL.
  Setup +1,010 / hold +0,499 ns (modelo lento); +6,968 / +0,215 ns (modelo rápido). Fmax 111,2 MHz.
  Totalmente restringido. Pin-out confirmado (TX=24, RX=30). ROM .hex cargadas.
- `.sof` en quartus/output_files/contador_ibmetro.sof (no programado).
- Punto más justo: a2_num en interprete_uart (9,03 de 10 ns). Margen de LE para el LCD: unos 900 LE.
- Falta: tb_sistema (verificador-sim, en curso) y completar el LaTeX con los resultados.

## 2026-12-22 · Verificación del sistema: PASA

- verificador-sim: sim/tb_sistema.v (casos 0 y a–k, conteos exactos con tolerancia ±0 y la fórmula de
  ventana de T ciclos) y sim/correr_todo.sh. Los 3 bancos PASAN. Sin probar: alarma del PLL y desborde real de 2^40 (se usó force).
- Mejoras pedidas a disenador-rtl: reiniciar la ventana de frecuencia al cambiar FREQ:GATE o la config. de un canal;
  derivar T_MUL10/F_MUL10 de CLK_HZ en el top.
- Después: recompilar y que documentador-latex complete los capítulos 4, 6 y 7.

## 2026-12-22 · Mejoras de la verificación aplicadas

- disenador-rtl: el cambio de FREQ:GATE o de la configuración de un canal descarta la ventana de frecuencia (§11.6);
  T_MUL10/F_MUL10 se derivan de CLK_HZ (§11.7). Caso l nuevo en tb_sistema.
- Los 3 bancos PASAN. Quartus: 3789 LE (82 %), setup lento +0,721 ns, hold +0,499 ns, Fmax 107,77 MHz. Sin avisos críticos.
- Jefe: comentario viejo del caso e en tb_sistema corregido (solo el comentario).
- En curso: documentador-latex completa los capítulos 4, 6 y 7 con las cifras reales.

## 2026-12-22 · Documentación completa y fallo de la ventana larga

- documentador-latex: contador.pdf de 51 páginas, 0 errores y 0 referencias indefinidas. Capítulos 4, 6 y 7 completos.
  Quedan 5 \pendiente, todos de la placa o del autor (portada, f máx. medida, ppm del oscilador,
  supuestos en placa, pruebas en placa).
- Fallo encontrado: con FREQ:GATE > 42949 ms, M (32 b) se desborda. Decisión del jefe: limitar FREQ:GATE
  a 1..40000 ms (§11.3). Se lo pasé a protocolo-uart, con los comentarios viejos (snap de 5 ciclos, defparam).
- Después: el documentador cambia 65535 → 40000 en la tesis y quita la limitación.

## 2026-12-22 · FREQ:GATE limitado a 40000 ms

- protocolo-uart: validación con MAX_FGATE = 40000; comentarios viejos corregidos; pruebas de límite 40000/40001.
- Los 3 bancos PASAN. Quartus: 3784 LE (82 %), setup +0,819 / hold +0,499 ns (lento), Fmax 108,92 MHz.
- Documentador: actualizando la tesis con el límite y las cifras finales.

## 2026-12-22 · Cierre de la etapa de diseño

- Tesis actualizada: 51 páginas, 0 errores. 5 \pendiente (portada y pruebas en placa).
- Estado: RTL, simulación (3 bancos PASAN), Quartus (.sof listo) y documentación completos.
- Próximo paso (usuario): programar la placa y probar los supuestos (UART 24/30, selector del pin 70, pin 73,
  f máx. por ruta). Después: LCD I2C (unos 824 LE libres).

## 2026-12-22 — Primera programación en la placa (JTAG)

- Problema: Quartus 13.0 no veía el USB-Blaster. El dispositivo tenía WinUSB (libwdi/Zadig) y luego el driver
  Altera 2009 (2.4.16), que Windows 11 bloquea por firma (Code Integrity, código 39).
- Solución: se borraron los paquetes libwdi (oem107, oem173) y el Altera viejo (oem101), y se instaló el driver
  de `C:\intelFPGA_lite\24.1std\qprogrammer\drivers\usb-blaster`. El `quartus_pgm` de la 13.0 funciona con él.
- `jtagconfig`: USB-Blaster [USB-1], 020B10DD EP2C5. Programación con contador_ibmetro.sof: "Configuration succeeded".
- Volátil (se pierde al apagar). Siguiente paso: probar `*IDN?` por el FT232 (COM5).

## 2026-12-22 — Prueba del contador en la placa

- Prueba de LED y botones (`prueba_leds/`, `prueba_botones/`): todo funciona salvo el LED AUTO (pin 65):
  medición del usuario, 0,6 V en modo diodo con la FPGA puesta y LED bien sin ella → pin 65 dañado. Se descarta.
- UART sin respuesta al principio. La sonda `prueba_uart/` mostró pin 24 = TX correcto, pin 30 = RX correcto
  (250 flancos con 50 "U"), pin 31 (ESP32) flotando en 0 → la AND bloqueaba la RX. Pull-up + `USAR_ESP32 = 0`.
- Resultados con un generador de 0–4 V en el BNC1 (fuente 1, pin 104):
  - `FREQ?` = 9999,851 Hz (N=9999, M=99991487); con `FREQ:GATE 10000`: N=99997 M=999984884 → 9999,85 Hz.
  - `GATE 1000` → C1=10000 exacto, T=1.000000000. `GATE 2000` → 20000 (flanco R), 39999 (B), 19999 (F).
  - Conteo libre coherente: con R/B/F en el mismo pin, las cuentas mantienen la relación exacta 1:2:1 en cada `COUNT?`.
  - `!WARN` y `!FIN` llegan solos. La alarma bit 1 (sin señal) se activa en los canales sin señal: es lo esperado.
- La diferencia de unos −15 ppm a 10 kHz viene del oscilador de 50 MHz o del generador: falta un patrón para separarlas.
- Prueba con los 2 BNC a 0–5 V (fuentes 1 y 3). FREQ? (ventanas de 1 s y 10 s): BNC1 = 49999,221 Hz, BNC2 = 9999,844 Hz.
  GATE 120000: T=120.000000000, C1=5999906 (49999,22 Hz), C2=1199981 (9999,84 Hz), sin alarmas.
  Los dos canales están a −15,6 ppm: el error común apunta al oscilador de 50 MHz de la placa (o a una referencia común del generador).
- Repetibilidad: 5 × GATE 120000 seguidos. C1 = 5999904 en las 5 (desviación 0), C2 = 1199981 en las 5 (desviación 0). Sin alarmas.
  Media: 49999,2000 Hz (−16,0 ppm) y 9999,8417 Hz (−15,8 ppm). FREQ? baja 49999,203 → 49999,195 en ~10 min
  (−0,16 ppm, deriva térmica). Con la prueba anterior (C1=5999906) hay 2 cuentas (0,33 ppm) de diferencia.
  La trazabilidad necesita calibrar contra un patrón trazable (falta).

## 2026-12-22 — Prueba del LCD 1602 por I2C

- `prueba_lcd/`: maestro I2C a 100 kHz en colector abierto (SDA 44, SCL 47; pull-up de 10 kΩ y 2N7002 a 5 V en la placa),
  búsqueda de la dirección del PCF8574 e inicio del HD44780 en 4 bits (P0=RS P1=RW P2=EN P3=luz P4..P7=D4..D7).
- Simulado con un PCF8574 de modelo (`tb_lcd.v`). En la placa: el LCD muestra "IBMETRO I2C:0x27" y los segundos avanzan.
  Dirección del módulo = **0x27**. Ocupa 325 LE (7 %).

## 2026-12-22 — LCD integrado al contador (v1.2)

- El usuario delegó el diseño. Especificación §11.9 (jefe de proyecto) → `disenador-rtl`: `rtl/lcd_estado.v`
  (I2C + HD44780 + BCD de 48 bits), `ocupado` en `interprete_uart`, mux/snap en `contador_top`, modelo
  PCF8574/HD44780 y caso m en `tb_sistema`.
- Los 3 bancos PASAN (tb_sistema 620 s). Quartus: 4270 LE (93 %), Fmax 110,18 MHz, 0 Critical Warnings.
- En la placa: programado, UART OK. 60 COUNT? seguidos con el LCD activo, 0 incoherentes. Los conteos dieron 0
  en las 12 entradas porque no había señal. Con un generador en BNC1 (fuente 1): GATE 1000 → 30000, FREQ? = 29999,492 Hz, GATE 10000 → 299995. Falta que el usuario mire el LCD.
- Ráfaga con señal y LCD activo: CH1 (R) y CH2 (B) sobre BNC1 a 30 kHz, 200 COUNT? seguidos → 0 incoherentes
  (|2·C1−C2| ≤ 1, que es la fase del flanco de bajada). STOP: T=4.126508700 C1=123794 C2=247587.
- Tesis v1.2 (documentador): 62 páginas, 0 errores. Corregido el ejemplo de la línea 2 en §11.9 (16 caracteres).
- Confirmado por el usuario en la placa: el LCD integrado muestra "AUT FIN 10.0" y la línea 2 recorre los canales. Falta: modo manual con los botones.
- Repetibilidad con el LCD integrado (v1.2): 5 × GATE 120000 en C1 (BNC1, unos 30 kHz). T=120.000000000 en las 5 corridas.
  C1 = 3599940, 3599939, 3599940, 3599940, 3599940 (media 3599939,8; desviación 0,45 cuentas = ±1 de resolución).
  f media 29999,4983 Hz (desviación 0,0037 Hz; −16,7 ppm frente a 30 kHz). FREQ? 29999,496–29999,499 Hz. Sin alarmas.
  En el primer intento, un GATE no arrancó (alarma bit 3: comando inválido; un carácter dañado). No volvió a pasar.

## 2026-12-22 — Grabación permanente (EPCS4, AS)

- `quartus_pgm -m AS -o "pv;contador_ibmetro.pof"` (v1.2 con LCD, misma compilación que el .sof): borrado y programación sin errores.
- Con el USB-Blaster en el conector AS, la FPGA no responde hasta soltar el cable o reiniciar la alimentación (es normal en AS).
- Guía para el programa de PC en C#: `docs/guia_programa_csharp.md` (conexión, protocolo, regex, clase de ejemplo, ideas).

## 2026-12-23 — v1.3: fuentes por defecto en los BNC de 5 V

- Problema: con la placa arrancando desde la EPCS, no contaba los pulsos de los BNC (señal de 0 a 6,48 V con ruido).
  La causa era la configuración por defecto: CH1=0 y CH2=2 (rutas de 3,3 V). Un barrido de las 12 fuentes mostró
  señal solo en las fuentes 1 (unos 1100 Hz) y 3 (unos 1195 Hz). Con `CH:SRC 1 1` y `CH:SRC 2 3` contaba: GATE de 10 s
  dio C1=10985 y C2=11939. La frecuencia varía un 3–4 % entre lecturas. Con flanco B se cuenta casi exactamente el
  doble, así que no hay rebotes. Al subir FILT la cuenta baja, lo que indica pulsos angostos o un nivel inestable.
  Se aconseja no pasar de 5 V.
- Cambio aprobado por el usuario (§11.10): `SRC_DEF` = `32'hB731A631`, que deja CH1=1 y CH2=3 en el arranque, con
  `*RST` y en los modos manual y automático. Bancos ajustados (`tb_sistema` intercambia los estímulos 0↔1 y 2↔3;
  `tb_interprete` usa el nuevo valor). La tabla de cambios para el desarrollador de C# está en
  `docs/guia_programa_csharp.md` §0.
- Verificación: tb_humo_nucleo, tb_interprete y tb_sistema PASAN (799 s). Quartus: 4258 LE (92 %), 0 advertencias
  críticas, holguras +0,793 / +0,499 / +0,215 ns.
- Grabación AS (14:43): se leyó el ID 0x12, el borrado y la grabación no dieron error, pero **la verificación falló** dos
  veces y el blank-check falló después de borrar. La lectura del EPCS por AS no es fiable en este estado. La EPCS
  puede haber quedado borrada o a medias. Se generó `quartus/output_files/contador_ibmetro.jic` para grabar por
  JTAG (indirecto, con el SFL) si la grabación por AS sigue fallando.

## 2026-12-24 — Repositorio en GitHub y análisis del ruido de entrada

- El proyecto se subió a github.com/redprogramer100/Modulo-de-contaodor-FCA3100-en-FPGA (rama `main`), con un README
  con diagramas Mermaid. No se subieron los manuales de terceros (PDF), el zip del esquemático, `db/` ni los reportes.
- Capturas del osciloscopio (`imagenes/`): pulsos de 0 a 5,5 V de 1,08 a 1,17 kHz, con picos en el nivel alto (hasta
  6,56 V) y un subpico de −0,64 V. Conclusión (`docs/analisis_senal_entrada.md`): el ruido no produce cuentas
  (la relación B/R es de 2,0). No hace falta un filtro nuevo, basta con `CH:FILT n 20`. Queda pendiente la prueba con
  los 2 canales en la misma fuente y filtros distintos.
