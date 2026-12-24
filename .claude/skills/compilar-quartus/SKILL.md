---
name: compilar-quartus
description: Compila el proyecto Quartus II 13.0 del contador FPGA (quartus/contador_ibmetro), revisa el timing con quartus_sta y resume los recursos usados. Úsalo después de cambiar rtl/, pines o restricciones.
---

# Compilar en Quartus II 13.0

Quartus está en `C:/altera/13.0/quartus/bin64/`. El proyecto está en `quartus/`, con revisión
`contador_ibmetro`.

```bash
cd quartus && Q=/c/altera/13.0/quartus/bin64
$Q/quartus_sh.exe --flow compile contador_ibmetro 2>&1 | tail -20
```

Etapas sueltas para iterar más rápido:

```bash
$Q/quartus_map.exe contador_ibmetro -c contador_ibmetro   # síntesis, unos 20 s
$Q/quartus_fit.exe contador_ibmetro -c contador_ibmetro
$Q/quartus_asm.exe contador_ibmetro -c contador_ibmetro   # genera output_files/contador_ibmetro.sof
$Q/quartus_sta.exe contador_ibmetro -c contador_ibmetro
```

## Qué revisar

```bash
grep -E "Total logic elements|Total memory bits|Total pins|Embedded Multiplier" output_files/contador_ibmetro.fit.summary
grep -iE "critical warning" output_files/*.rpt | sort -u | head -30
grep -A3 -E "Slow Model Setup Summary|Slow Model Hold Summary|Fast Model Setup Summary|Fast Model Hold Summary" output_files/contador_ibmetro.sta.rpt
grep -A6 "Slow Model Fmax Summary" output_files/contador_ibmetro.sta.rpt
```

- El slack de setup y de hold debe ser positivo en el modelo lento y en el rápido. El Fmax del reloj del PLL debe
  ser mayor que 100 MHz.
- El aviso 20028 (compilación en paralelo sin licencia) no importa.
- "Timing requirements not met" o rutas sin restricción en `clk` son fallos: infórmalos.
- Si `Total logic elements` pasa del 90 %, avisa: el ajuste se vuelve inestable.
