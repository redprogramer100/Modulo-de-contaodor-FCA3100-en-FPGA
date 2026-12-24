---
name: simular-modelsim
description: Compila y corre en ModelSim ASE (Quartus 13.0) los bancos de prueba del contador FPGA en sim/. Úsalo para revisar la sintaxis Verilog de rtl/ o para correr uno o todos los bancos tb_*.v y leer si pasan o fallan.
---

# Simular con ModelSim ASE

ModelSim está en `C:/altera/13.0/modelsim_ase/win32aloem/` (`vlib`, `vlog`, `vsim`).
Trabaja siempre dentro de `sim/`. La librería `work` y los `.wlf` ya están en `.gitignore`.

## Solo revisar sintaxis

```bash
cd sim && MS=/c/altera/13.0/modelsim_ase/win32aloem
$MS/vlib work 2>/dev/null; $MS/vlog -work work +define+SIMULACION +incdir+../rtl/gen ../rtl/*.v
```

## Correr un banco de prueba

```bash
cd sim && MS=/c/altera/13.0/modelsim_ase/win32aloem
$MS/vlib work 2>/dev/null
$MS/vlog -work work +define+SIMULACION +incdir+../rtl/gen ../rtl/*.v tb_<nombre>.v
$MS/vsim -c -do "run -all; quit -f" work.tb_<nombre> | tee log_tb_<nombre>.txt
grep -E "RESULTADO|Error|Fatal" log_tb_<nombre>.txt
```

## Correr todos

`bash sim/correr_todo.sh` corre cada `sim/tb_*.v` y al final imprime una tabla
`banco | PASA/FALLA`. Sale con código 1 si alguno falla.

## Notas

- `+define+SIMULACION` hace que `pll_sys` pase el reloj sin el `altpll`. El banco genera 100 MHz
  (periodo de 10 ns, `` `timescale 1ns/1ps ``).
- Un banco que no imprime `RESULTADO:` se cuenta como fallido (probablemente se colgó: agrega un
  tiempo límite con `#` y `$finish`).
- Las simulaciones largas (compuertas de segundos) se hacen con parámetros reducidos
  (`CLK_HZ` de simulación, `BAUD` alto). Dilo en el informe.
