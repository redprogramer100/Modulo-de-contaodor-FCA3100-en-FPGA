# Análisis de la señal de entrada y del ruido (2026-12-23)

Capturas de osciloscopio de la señal que entra a los BNC de la placa (`imagenes/TEK00057.PNG` y `TEK00058.PNG`).
Base de tiempo de 400 µs/div, 2 V/div, filtro de ruido del osciloscopio apagado.

| | TEK00057 (13:19:15) | TEK00058 (13:20:05) |
|---|---|---|
| Frecuencia (osciloscopio) | 1,084 kHz | 1,171 kHz |
| Nivel alto (cursor) | 5,52 V | 5,52 V |
| Nivel bajo (cursor) | −0,08 V | −0,08 V |
| Máximo | 6,24 V | 6,56 V |
| Mínimo | −0,64 V | −0,64 V |

![TEK00057](../imagenes/TEK00057.PNG)
![TEK00058](../imagenes/TEK00058.PNG)

## 1. Qué se ve

- **Es un tren de pulsos cuadrados limpio de 0 a 5,5 V**, con un ciclo de trabajo cercano al 50 %. Cada pulso dura
  unos 0,45 ms.
- **El ruido está solo en el nivel alto.** Son ráfagas de picos cortos (de microsegundos o menos), que suben hasta
  6,2–6,6 V y bajan algo menos de 1 V. El nivel bajo está limpio.
- Hay un **subpico de −0,64 V** en algunos flancos de bajada, típico de un cable sin terminar o de una tierra
  larga.
- **La frecuencia de la fuente cambia:** 1,084 kHz y 1,171 kHz con 50 s de diferencia, un 8 %. Esto coincide con lo
  que midió la placa (de 1093 a 1207 Hz entre lecturas). La variación está en la señal, no en el contador.

## 2. ¿Puede este ruido producir cuentas falsas?

Para que haya una cuenta falsa, un pico tiene que cruzar el **umbral lógico** de la FPGA. Cyclone II usa
LVTTL de 3,3 V: es 0 por debajo de 0,8 V y 1 por encima de 1,7 V, y la FPGA **no tiene histéresis**. En la ruta de
5 V (R25/R26 y el desplazador 2N7002), el nivel alto de 5,5 V llega como 3,3 V a la FPGA.

- Los picos **hacia arriba** (6,5 V) no importan: la señal ya está en 1 y el desplazador limita a 3,3 V del lado de
  la FPGA.
- Los picos **hacia abajo** dentro del nivel alto bajan menos de 1 V, hasta unos 4,5 V. Quedan muy lejos del umbral,
  así que no generan un flanco.
- El nivel bajo no tiene ruido, de modo que tampoco hay flancos falsos en el 0.

**Evidencia medida en la placa** (2026-12-23):

| Prueba | C1 (BNC1) | C2 (BNC2) |
|---|---|---|
| Flanco de subida (R) | 1093–1134 Hz | 1177–1207 Hz |
| Ambos flancos (B) | 2209,8 Hz | 2390,2 Hz |
| Relación B / R | ≈ 2,0 | ≈ 2,0 |

Si el ruido generara flancos extra, contar ambos flancos daría **mucho más** que el doble, porque cada pico que cruza
el umbral suma 2 flancos. Sale casi exactamente el doble, así que **el ruido actual no produce cuentas falsas.**

Durante la prueba, al subir `CH:FILT`, la cuenta de C1 bajó: 1100 Hz con FILT 0 y 975 Hz con FILT 100. Pero C2 no
bajó de forma regular (1199, 1180, 1160, 1156 y 1171), y la fuente cambia un 8 % en menos de un minuto. Lo más
probable es que esa bajada sea **deriva de la fuente**, no un efecto del filtro. Esto se confirma con la prueba del
§4.

## 3. ¿Hace falta un filtro nuevo?

**No hace falta desarrollar un módulo nuevo.** El contador ya tiene un **filtro digital por canal** (`CH:FILT n`).
Solo acepta un cambio de nivel si se mantiene durante `n` ciclos seguidos de 10 ns. Funciona igual que el filtro
de ruido de los contadores comerciales.

| `CH:FILT` | Rechaza picos más cortos que | Frecuencia máxima que pasa (50 % de ciclo) | ¿Sirve para esta señal (pulsos de 450 µs)? |
|---|---|---|---|
| 0 | (sin filtro) | ~50 MHz (límite del muestreo) | sí |
| 10 | 100 ns | ~5 MHz | sí |
| **20** | **200 ns** | **~2,5 MHz** | **sí (recomendado)** |
| 100 | 1 µs | ~500 kHz | sí |
| 255 | 2,55 µs | ~196 kHz | sí |

**Recomendación de firmware:** para señales como esta (kHz), usar `CH:FILT 1 20` y `CH:FILT 2 20` (200 ns). Así se
rechaza cualquier pico corto que algún día cruce el umbral, sin cambiar la cuenta de pulsos de cientos de microsegundos.
Solo agrega un retardo fijo de 200 ns, igual en todos los flancos, que no afecta ni la cuenta ni la frecuencia. Se
puede dejar así por defecto en el firmware (como en la v1.3 con las fuentes), pero entonces la frecuencia máxima
baja a unos 2,5 MHz. Por eso conviene decidirlo después de medir la frecuencia máxima real de la ruta de 5 V (un
`\pendiente` del documento).

## 4. Prueba para confirmarlo (cuando la placa esté funcionando)

La forma limpia de medir el efecto del filtro, sin que influya la deriva de la fuente: poner **los dos canales en
la misma entrada** con filtros distintos y contar **con la misma compuerta**.

```
CH:SRC 1 1
CH:SRC 2 1
CH:FILT 1 0
CH:FILT 2 20      (repetir con 50, 100, 255)
GATE 10000 1,2
```

Si `C1 == C2` (±1), el filtro no pierde pulsos y el ruido no agrega cuentas. Si `C1 > C2`, hay pulsos o picos más
cortos que el filtro, y conviene mirar la señal con el osciloscopio después del desplazador.

## 5. Recomendaciones de hardware (opcionales)

1. **Amplitud:** bajar el generador a 5 V. Los picos de 6,5 V están por encima de lo nominal de la ruta de 5 V.
   El 2N7002 aguanta 60 V, pero el margen sobre lo diseñado es pequeño.
2. **Cableado:** usar un coaxial corto con la tierra en el BNC y, si la fuente es de 50 Ω, una terminación de 50 Ω.
   Así se reducen el subpico de −0,64 V y la oscilación del nivel alto.
3. **En la próxima versión del PCB:** poner un **disparador Schmitt** (74LVC1G17 o 74HC14) antes de la FPGA, para
   tener histéresis, o un RC pequeño (100 Ω y 1 nF, τ = 100 ns). La Cyclone II no tiene histéresis en sus entradas.

## Conclusión

El ruido de las capturas **no afecta el conteo**: la relación de flancos B/R es de 2,0 y los picos no se acercan al
umbral. La variación de las lecturas viene de la **fuente**, que cambia de frecuencia. Como protección, basta con
usar el filtro digital que ya existe (`CH:FILT n 20`). No hace falta un filtro nuevo. La prueba del §4 lo
confirmaría con números.
