# NeiWiz — temperatura de color por bombilla (diseño)

## Intención

Añadir un control de temperatura de color por bombilla al panel de NeiWiz. Es un
uso secundario: no debe competir con el brillo ni ocupar espacio en la fila
cuando no se está usando. Sin grupos ni control global.

Esta función amplía el diseño v1, que excluía explícitamente la temperatura de
color.

## Objetivos

- Mostrar y ajustar la temperatura de color de cada bombilla que la soporte.
- Mantener la fila compacta cuando el control está cerrado.
- Ajuste continuo de 2200 K a 6500 K y tres atajos: Warm 2700 K, Neutral
  4000 K, Cool 6500 K.
- Reutilizar el comportamiento del brillo: actualización optimista, un comando
  al soltar, reversión y aviso si la bombilla falla.

## No objetivos

- Colores, escenas, efectos, horarios o automatizaciones.
- Grupos, habitaciones o «todas».
- Guardar la temperatura en la configuración del applet; es estado de la
  bombilla y se relee en cada consulta.
- Sincronización en tiempo real con cambios hechos desde el móvil.

## Interacción

- Un botón con icono de termómetro aparece en la fila solo si la bombilla
  reporta temperatura (`temperature > 0`). El lápiz de renombrar queda a su
  derecha.
- Al pulsarlo, la fila crece y muestra dentro de ella:
  - un slider de 2200 a 6500 K, paso 100, con pista en degradado cálido→frío;
  - el valor actual, p. ej. `2700 K`;
  - los presets Warm / Neutral / Cool.
- No hay panel flotante ni tarjeta: el control empuja las filas de abajo.
- Solo una fila puede tener la sección abierta a la vez.
- El control se comporta como el brillo: solo se habilita con la bombilla
  encendida, online y sin comandos en vuelo. Si se apaga o se va la conexión,
  la sección se oculta.
- El slider envía al soltar; los presets envían al pulsar. Si el valor no
  cambia, no se envía nada.

## Contrato con el helper

- Estado (`state` y `discover`): cada bombilla incluye
  `"temperature": <int 2200..6500> | null`. `null` significa que la bombilla no
  reporta temperatura y la UI no muestra el termómetro.
- Comando: `set --ip <ip> [--mac <mac>] --temperature <K>`, que envía
  `setPilot` con `{"state": true, "temp": <K>}`.
- Los valores fuera de rango se recortan a 2200–6500; los no numéricos se
  rechazan.
- El helper sigue siendo solo stdlib y sin estado persistente.

## Detección de soporte y límites conocidos

- El soporte se deduce de `temp` en la respuesta `getPilot`; si falta, de
  `cctRange` en `getModelConfig` (rango con máximo mayor que el mínimo). Es la
  señal fiable sin tabla de modelos.
- Algunas escenas y modos de color omiten `temp`; en ese caso el control
  aparece con el extremo cálido del rango (2700 K) como valor de partida hasta
  que se ajuste.
- El rango 2200–6500 K es el habitual de las WiZ regulables en temperatura; no
  se ha verificado contra el hardware real del usuario.
- Las bombillas de blanco fijo no muestran el control.

## Copy y accesibilidad

- La UI sigue en inglés, como el resto del widget.
- Nombres accesibles: `Color temperature of <bombilla>`, y los presets
  `Warm light for <bombilla>`, etc.
- El botón lleva tooltip «Color temperature».

## Pruebas

- Helper: lectura, recorte, valor ausente, envío por UDP y CLI.
- Modelo QML: recorte y normalización del rol `temperature`.
- Fila: botón oculto sin soporte, emisión de señales, commit del slider y de
  presets, nombre accesible, sección oculta con la bombilla apagada.
- Panel: solo una sección abierta a la vez.
