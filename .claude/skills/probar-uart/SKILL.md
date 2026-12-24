---
name: probar-uart
description: Prueba el contador FPGA real por el puerto serie con herramientas/cliente_contador.py (pyserial). Úsalo solo cuando el usuario pida probar la placa conectada; lista los puertos y pide confirmar cuál es el del FT232.
---

# Probar la placa por UART

**Nunca escribas en COM11**: es el controlador de la CNC del taller y se congela.
Antes de abrir un puerto, lista los puertos y confirma con el usuario cuál es el del FT232RL.

```bash
python -I -m serial.tools.list_ports -v          # buscar "FT232R" / VID 0403
python -I herramientas/cliente_contador.py --puerto COMx --lista "*IDN?" "STAT?"
python -I herramientas/cliente_contador.py --puerto COMx                    # modo interactivo
python -I herramientas/cliente_contador.py --puerto COMx --prueba-basica    # secuencia de humo
```

La prueba básica envía `*IDN?`, `*RST`, `STAT?`, `GATE 1000`, espera `!FIN` y luego `FREQ?`,
y muestra lo que respondió y cuánto tardó. Si `*IDN?` no responde nada:
1. Revisa que la FPGA esté programada y el LED AUTOMATICO encendido (selector en automático).
2. Prueba con 24 y 30 intercambiados en el .qsf (supuesto de §4 de la especificación).

Si falta pyserial: `python -m pip install pyserial` (pide permiso antes de instalar).
