---
name: programar-fpga
description: Programa la FPGA EP2C5T144C8 del contador por JTAG (USB-Blaster) con el .sof compilado. Solo cuando el usuario lo pide explícitamente en ese momento.
disable-model-invocation: true
---

# Programar la FPGA (JTAG, volátil)

Solo cuando el usuario lo pida. Confirma antes que la placa está alimentada y que el USB-Blaster está conectado.

```bash
Q=/c/altera/13.0/quartus/bin64
$Q/jtagconfig.exe                       # debe listar USB-Blaster y EP2C5
$Q/quartus_pgm.exe -c USB-Blaster -m JTAG -o "p;quartus/output_files/contador_ibmetro.sof"
```

- La programación por JTAG se pierde al apagar la placa. Para que quede grabada en la EPCS4 (modo AS
  o JIC) hace falta un paso aparte: pregunta al usuario antes, porque reemplaza lo que tiene grabado.
- Después de programar, los 5 LED se encienden 300 ms (prueba de lámparas). Luego sigue con `probar-uart`.
