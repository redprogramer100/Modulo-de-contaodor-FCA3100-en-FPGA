---
name: generar-tablas
description: Regenera las tablas del intérprete UART del contador FPGA (hash de comandos y ROM de textos en rtl/gen/) con herramientas/generar_tablas.py. Úsalo después de agregar, quitar o renombrar un comando o un texto de respuesta.
---

# Generar las tablas de comandos y textos

```bash
python -I herramientas/generar_tablas.py
```

El script:
1. Lee la lista de comandos y textos que está dentro del propio script (sección `COMANDOS` y `TEXTOS`).
2. Calcula el hash de 24 bits de cada comando (`h = rotl5(h) ^ c`, h0 = 0, en mayúsculas) y su
   longitud, y comprueba que no haya colisiones. Si hay una, para con error.
3. Escribe `rtl/gen/comandos.vh` (`localparam` `CMD_<NOMBRE>_H` / `_L` y el código interno de cada comando),
   `rtl/gen/textos.vh` (dirección y longitud de cada texto) y `rtl/gen/textos.hex` (la ROM,
   un byte por línea, para `$readmemh`).
4. Escribe `rtl/gen/comandos.hex` (tabla de comandos para una M4K, indexada por
   `f_cmd_indice(hash)`; busca un pliegue de 8 bits sin colisiones) y ensambla el microprograma
   de las respuestas (`PROGRAMAS` en el script) en `rtl/gen/micro.hex` y `rtl/gen/micro.vh`.
   Para cambiar el formato de una respuesta se edita `PROGRAMAS`, no el Verilog.

Nunca edites a mano los archivos de `rtl/gen/`. Después de generar, corre la sintaxis con
`simular-modelsim` y el banco del intérprete. Si el comando es nuevo, actualiza también
`docs/especificacion.md` §8 (con el `jefe-proyecto`) y `herramientas/cliente_contador.py`.
