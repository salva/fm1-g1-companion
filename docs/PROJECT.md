# Proyecto de canción `fm1-companion/song/1`

JSON UTF‑8 abierto, sin dependencias de rutas, puertos ni servicios. Es un
formato del Companion. El intercambio estándar de notas es **SMF tipo 1**,
96 pulsos por negra; los canales se reutilizan tras 15 pistas y no contienen
los sonidos de H1. El WAV es la mezcla estéreo a 44,1 kHz y 24 bits.

## Contrato de lectura

* `format`: identificador exacto indicado arriba. `source` identifica la
  captura por SHA‑256 y los componentes `state` y `record` por offset y
  secuencia. Es procedencia, no una referencia que deba abrirse.
* `music`: modelo de la revisión. `tempo` en BPM, `meter` como
  `[numerador, denominador]`, `ppq`, `loop_ticks`, `swing`, `tune` y `mode`
  (`loop` o `step`). Los controles de síntesis usan unidades nativas H1.
* `music.events`: lista de eventos en orden de origen, incluidos los
  simultáneos. `tick` desde cero, `on` booleano, `note` y `velocity` MIDI.
  La velocidad ON almacenada como cero en H1 se presenta como 127.
  `layer` identifica una capa desde 1 (0: sin capa); `part` identifica
  el sonido grabado, no una sección del arreglo. En H1LP v2, `part` es
  `1 + 9 × índice de instrumento + índice de algoritmo`; 0 indica ausencia.
* `music.layers`: capas ocupadas con `id`, `part`, etiqueta `instrument`
  (nula si se desconoce), `knobs`, `adsr`, `lfo`, `attenuation`, `mute` y
  `solo`. `layers_enabled` indica si se aplican. `instruments` describe
  los 16 bancos globales por índice desde cero, su algoritmo seleccionado,
  envolvente, LFO, efectos `[echo,time,space,tone]`, arpegiador y atenuación.
* `steps` guarda las posiciones ocupadas (`step` y `slot` desde cero,
  `note`, `velocity`, `part`, `layer`); `step_grid` conserva el selector
  de rejilla (0, 1, 2 para 1/8, 1/16, 1/32). `bars` indica los compases
  pedidos, potencias de dos de 1 a 128; si falta en un proyecto anterior
  se lee de H1SG. `arrangement.enabled` activa SONG. Cada entrada de `parts`
  contiene los identificadores de capa de una vuelta. Las capas ausentes de
  `known_layers` atraviesan todas las partes. La selección solo tiene prioridad.
* `h1`: extensión de reproducción del perfil `H1@144e131`. `state` es el
  cuerpo H1H1 v9 y `record` es H1LP v2 seguido de H1SG, como listas de
  bytes originales, sin cabeceras de sectores. `sha256` cubre su
  concatenación en ese orden. No incluye firmware, calibración ni el
  resto de la flash. Los bytes conservan también ajustes de usuario:
  no son necesarios para intercambiar solo notas mediante SMF.

## Límites de la primera versión

`edit` transpone las notas del modo elegido en la capa indicada o cambia sus
controles 1–4 (0–100), con capas habilitadas. Cada salida es un
archivo nuevo. El adaptador también admite en `music` tempo 40–240, altura
y velocidad de eventos y atenuación de capa 0–100. Al modificar JSON a mano
hay que mantener emparejados ON y OFF. La suma de la extensión protege los
originales, no las ediciones ni la procedencia.

Para renderizar, el Companion aplica los campos editables a copias en RAM,
reinterpreta los componentes y exige igualdad con `music`. La lectura está
limitada a 4 MiB. Cambios de longitud del bucle,
resolución, capas adicionales y perfiles desconocidos quedan fuera del
adaptador actual. No se reconstruyen sectores de flash.

## Notas LOOP

`editor-info` añade `loop_notes` con el índice de ataque `event` y de
liberación `release` en `music.events`, desde 1 y válidos en esa revisión.
Se emparejan por capa, instrumento y altura. Si `release` es nulo, el
final no es inequívoco y la nota individual queda protegida. En ese caso
la barra solo señala el intervalo hasta el siguiente evento de la tecla.

```sh
fm1-h1 revise origen.json nueva.json '[{"op":"note","layer":1,"tick":48,"duration":20,"note":71,"velocity":77}]'
```

Para modificar una nota incluye `"event":N` en `note`; para borrarla usa
`{"op":"delete_note","layer":1,"event":N}`. Reconsulta los índices tras
insertar, mover o eliminar. Resolución de 96 ticks por negra, inicio desde
0, duración positiva, fin anterior a `loop_ticks`, velocidad 1–127. Máximo
2048 eventos contando ataques y liberaciones. Las operaciones del editor
rechazan nuevos solapamientos de una tecla en una capa. La reordenación
requiere eventos sin marcas reservadas. La extensión original no cambia.

## Revisiones de mezcla y arreglo

`save origen.json nuevo.json` valida y copia. `editor-info origen.json`
devuelve el modelo efectivo, la paleta de instrumentos y el índice de FX
activo (nulo si no está disponible). `revise` valida un lote de 1–256
operaciones antes de publicar una sola revisión:

```sh
fm1-h1 revise origen.json nuevo.json '[
  {"op":"mix","layer":1,"volume":80,"part":90,"adsr":[0,40,60,30]},
  {"op":"effects","fx":[15,3,25,50]},
  {"op":"duplicate","section":1},
  {"op":"toggle","section":2,"layer":1}
]'
```

Capas y partes empiezan en 1. `mix` acepta también `mute`, `solo`,
`knobs` y `lfo` (forma 0–5, frecuencia, profundidad, destino 0–6).
`part` reasigna LOOP y STEP juntos, manteniendo controles de capa.
FX (eco, tiempo 0–7, espacio, tono) procesa la mezcla como en H1.
Los porcentajes van de 0 a 100. El MIDI no reproduce la síntesis ni FX.
`song` con `enabled` activa o suspende el arreglo; `move` usa `section`
y `to`, `remove` elimina una parte. Se admiten hasta 16 partes.
Solo tiene prioridad sobre SONG, que a su vez tiene prioridad sobre mute.

## Tiempo y edición STEP

`step` y `slot` en JSON empiezan en 0. La lista se ordena por paso y
posición sin duplicados. Admite 64 pasos de ocho notas MIDI (0–127),
velocidades de 1 a 127. En origen H1 guarda nota + 1 y velocidad 0
significa 127. Acortar el patrón oculta las posiciones posteriores sin
borrarlas; transponer una capa afecta también a sus pasos ocultos.

Como en `core/synth.c`, se divide por dos la cantidad de compases hasta
que quepan compases completos en 64 pasos. Cada paso dura 48, 24 o 12 ticks.
En 1/8 y 1/16 el swing alarga el primero de cada par y acorta el segundo
en un 0,34 % por unidad de swing (0–100). La nota dura el 85 % del paso.
En patrones impares la siguiente vuelta vuelve a empezar por un paso largo.
El SMF redondea tiempos absolutos a ticks enteros y representa las notas
del patrón, no la interpretación del arpegiador. El WAV usa el secuenciador
del motor C con la duración del patrón por el número de partes de SONG.
