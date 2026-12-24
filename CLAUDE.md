# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Qué es

Contador de pulsos multicanal (4 canales, `NUM_CH`) para la placa IBMETRO, basada en una FPGA Altera Cyclone II
**EP2C5T144C8** (placa mínima). Hace conteo coherente, conteo por tiempo (compuerta), frecuencia
recíproca, alarmas en los LED, modo manual con botones y un protocolo ASCII por UART a la PC (FT232RL)
y al ESP32. Responde al usuario en **español sencillo**. No es un repositorio git.

**`docs/especificacion.md` es el contrato** (pines, interfaces entre módulos, protocolo y LED; la §11 v1.1 manda sobre el resto). Léelo
antes de tocar `rtl/` o `herramientas/`. Solo se cambia con la aprobación del usuario. `docs/seguimiento.md` es la bitácora.

## Equipo de agentes (`.claude/agents/`)

`jefe-proyecto` coordina y habla con el usuario (`claude --agent jefe-proyecto`). Reparte el trabajo entre
`disenador-rtl` (núcleo de medición, top), `protocolo-uart` (UART, intérprete, textos y cliente de PC),
`verificador-sim` (ModelSim), `integrador-quartus` (pines, .sdc, compilación) y
`documentador-latex` (`docs/latex/`). Orden de un cambio: especificación → RTL → simulación →
Quartus → documentación.

## Comandos (detalle en `.claude/skills/`)

```bash
python -I herramientas/generar_tablas.py                 # tras cambiar comandos/textos -> rtl/gen/
bash sim/correr_todo.sh                                  # todos los bancos (ModelSim ASE)
cd sim && MS=/c/altera/13.0/modelsim_ase/win32aloem && $MS/vlib work; \
  $MS/vlog +define+SIMULACION +incdir+../rtl/gen ../rtl/*.v tb_X.v && $MS/vsim -c -do "run -all; quit -f" work.tb_X
cd quartus && /c/altera/13.0/quartus/bin64/quartus_sh.exe --flow compile contador_ibmetro
cd docs/latex && xelatex contador.tex && xelatex contador.tex   # SIEMPRE dos pasadas
```

Los bancos son autoverificables e imprimen `RESULTADO: PASA` o `RESULTADO: FALLA`.

## Arquitectura (lo que no se ve en un solo archivo)

- Un solo dominio de reloj de **100 MHz** (`pll_sys`, 50 MHz × 2). Reset síncrono. Toda entrada asíncrona
  pasa por 2 FF. Con `+define+SIMULACION` el PLL se reemplaza por un cable.
- `contador_top` = `nucleo_medicion` (mide) + `interprete_uart` (protocolo) + `leds_estado` + `lcd_estado` (LCD 1602 I2C, 0x27). El LCD pide su propio `snap` solo con `ocupado`=0 del intérprete (§11.9). Se comunican
  con pulsos de orden de 1 ciclo y buses anchos por canal (el canal 1 en los bits bajos).
- **Coherencia**: `snap` copia los 8 contadores y el tiempo a registros sombra en el mismo flanco. Sale en el
  ciclo del fin de línea de cada comando. La compuerta copia a `fin` en el ciclo exacto de cierre.
- El intérprete analiza en flujo (hash de 24 bits + longitud de la palabra clave). Los textos están en
  ROM M4K (`rtl/gen/textos.hex`). La aritmética es secuencial y compartida (`mul_div_seq`, `bin2bcd_seq`).
  `rtl/gen/` se genera: no se edita a mano.

## Restricciones

- **Quartus II 13.0** (`C:/altera/13.0/`) es la última versión con Cyclone II. Verilog-2001, sin
  SystemVerilog. Comentarios en los `.v` **sin acentos** (Quartus 13.0 falla con UTF-8).
- 4608 LE y 26 M4K: nada de `*`, `/` ni `%` combinacionales sobre buses anchos.
- No programar la FPGA ni abrir puertos serie sin que el usuario lo pida. **COM11 es la CNC: nunca escribirle.**
- Las carpetas hermanas (`../codigoFinal`, `../codigo_nuevo_sincrono`, `../pruebaPLL`, `../PruebaJTAG`)
  son intentos anteriores: solo referencia. `codigoFinal` apunta a otro dispositivo (EP2C35) y tiene errores
  conocidos (anotados en `docs/seguimiento.md`).
- Confirmado en placa: TX PC = 24, RX PC = 30; BNC a 5 V = fuentes 1 y 3, que son las fuentes por defecto de CH1 y CH2 desde la v1.3 (§11.10). Cada cambio del protocolo o de la configuración por defecto se anota en `docs/guia_programa_csharp.md` §0 para el programa C#. LED AUTO (pin 65) y ESP32 descartados (§11.8). Por confirmar: nivel "manual" del selector (pin 70),
  y el pin 73 (marcado RST en la placa mínima).

## Referencias en la carpeta

Manuales Tektronix FCA3000 (usuario `077049301web.pdf`, programador `DBL_TEK_...pdf`), NI X Series
(`NI.pdf`), esquemático EasyEDA `Schematic_IBMETRO_2026-12-22.zip` (4 hojas PNG; descomprímelo fuera
del proyecto).
