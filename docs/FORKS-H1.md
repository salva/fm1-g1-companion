# Qué adoptar de los forks de H1 para G1

19 de diciembre de 2026 · Base de comparación: [H1 0.4.0](https://github.com/jakehandy/h1/tree/144e131c) y [G1 0.1.0](../firmware/g1/README.md).

**Objetivo: que sea fácil rescatar una idea, corregirla y empezar otra sin perder la primera.** Daría prioridad a ese recorrido frente a aumentar el número de instrumentos. Las propuestas de G1 de este documento son recomendaciones de diseño.

## 1. Componer en el panel

| Referencia | Qué aporta y qué tal funciona el diseño | Decisión para G1 |
|---|---|---|
| [mogenson](https://github.com/mogenson/h1/tree/2d53bcf6), [Robert-K](https://github.com/Robert-K/h1/tree/d51f8575) y [dougjberman](https://github.com/dougjberman/h1/tree/c6eab457) | H1 ya permite silenciar, aislar, ajustar volumen y borrar capas, pero obliga a mantener PLAY. Fijar la vista libera una mano. Robert ilumina la capa que suena; Doug evita que SELECT sin tecla cambie el tempo. Mogenson permite recuperar el sonido de una capa con tecla + EDIT para retocarlo. Carga sus parámetros en el instrumento activo: conviene dejar claro qué se está editando. | **Primero.** PLAY largo fija LAYERS, HOME sale. Mostrar número de capa e instrumento durante la edición, con posibilidad de cancelar. Probar dos capas del mismo instrumento: al corregir una, la otra debe sonar igual. Al salir de SOLO, recuperar la mezcla anterior. |
| [Robert-K: FREE](https://github.com/Robert-K/h1/blob/d51f8575/tests/free.c) | REC arma, la primera nota arranca y otro REC cierra al compás más cercano. Si se pulsa un poco antes, termina de grabar el compás; si se pulsa tarde, lo que sobra pasa al principio. Contador visible. Evita decidir la duración antes de tocar. | **Primero.** Opción FREE junto a BARS, conservando el modo fijo. Explicar el redondeo: no es un bucle de duración arbitraria. |
| [phixofor: Capture](https://github.com/phixofor/h1/blob/ac04eeab/tests/capture.c) | Recupera la última frase sin REC o añade lo improvisado a tiempo sobre el bucle. Conserva eventos de notas, no audio ni todos los movimientos del panel. El búfer de 3 KiB da para 256 eventos, unas 128 notas completas. Hay pruebas de notas sostenidas, silencios y captura repetida. El atajo provisional REC seguido de PLAY compite con iniciar una toma y con mantener REC para borrar. | **Alta prioridad**, junto con deshacer. Acción visible `CAPTURE` en SEQ, con indicación de lo recuperado y opción de descartarlo. Probar frases densas y cambios de instrumento. |
| [ezuk: pasos largos](https://github.com/jakehandy/h1/pull/89) | Mantener nota o acorde y girar KNOB 1; aparece la duración y una barra. Al soltar, vuelve el control del timbre. Resuelve bajos y acordes sostenidos sin menús. Valores 1, 2, 3, 4, 6, 8, 12 y 16; no permite todas las duraciones. | **Alta si se usa STEP.** Conservar el gesto y añadir una pista al mantener la tecla. Validar que el potenciómetro no haga saltar el timbre al volver. |
| [mogenson: escalas](https://github.com/mogenson/h1/blob/2d53bcf6/tests/v040.c) | BONK y TILT ignoran la escala: evita que dos teclas disparen el mismo golpe. Sin coste de interacción. | **Primero.** Revisar también PLUNK por algoritmo, según el mapa de percusión. |
| [pguigli](https://github.com/pguigli/h1/tree/30531a63) y [jordan-sussman](https://github.com/jakehandy/h1/pull/87) | HOME largo corta notas, colas, dron y secuenciador; el clic permanente sigue. La cuadrícula respeta el orden de PRESETS. La batería de tres niveles con aviso bajo es más útil a simple vista que ocupar las teclas; el rayo solo indica alimentación USB. | **Primero:** conservar HOME para silencio, decidir si cortar también el clic. Icono discreto, sin página POWER dedicada. Mostrar la cuadrícula solo al elegir instrumento. |

## 2. Varias canciones: combinar tres diseños

En H1, **SONG encadena combinaciones de capas dentro de una pieza**. Llamaría `PROJECTS` a la biblioteca de piezas independientes.

| Diseño | Acierto | Fricción o riesgo |
|---|---|---|
| [Robert-K, ocho memorias](https://github.com/Robert-K/h1/blob/d51f8575/README.md) | Teclas blancas y tarjetas en el mismo orden, puntos por capa, memoria actual pulsante. Guarda bucle, STEP, capas, arreglo y ajustes. El autoguardado del trabajo actual queda separado. | SAVE + tecla sobrescribe directamente; SEL + hueco vacío inicializa el trabajo sin deshacer. Cargar trae también MAX VOL, canal y reloj MIDI. [El código](https://github.com/Robert-K/h1/blob/d51f8575/app/app.c) borra la copia anterior antes de escribir la nueva; el CRC detecta daños, pero no recupera esa copia. |
| [BOB‑OS, rama de reconstrucción](https://github.com/nickypaolino/bob-os/blob/5c2c5a4/core/ui_seq.c) | Pantalla específica, selección separada de la carga, confirmación para sobrescribir y progreso visible. Dos bancos por canción y [pruebas de cortes de corriente](https://github.com/nickypaolino/bob-os/blob/5c2c5a4/tests/gates/g_seq_persist.c). | Solo dos canciones. `SAVED` y `EMPTY` no identifican la música. Mantener dos segundos para cada carga es lento. El secuenciador es distinto del de H1. |
| [A22](https://github.com/abektes/a22/tree/b9ba0b8), derivado independiente | Cuatro proyectos, aviso si hay cambios sin guardar, copias por proyecto desde el ordenador. | Memorizar cuatro teclas negras y combinaciones de tres controles es difícil. SAVE + tecla carga o guarda según el contenido del destino. |

**Propuesta de interacción para G1:**

1. Pulsar SAVE abre `PROJECTS`. Las teclas blancas solo seleccionan. Mostrar, por ejemplo, `03 · 96 BPM · 8 BAR · 4 capas` y marcar el proyecto activo y los cambios pendientes. HOME vuelve sin modificar nada.
2. Rotular las acciones en pantalla: `SAVE guardar · EDIT cargar · HOME salir`. Un hueco vacío no se carga. `NUEVO` es una acción explícita. Sacar los restablecimientos que H1 asigna a mantener SAVE de este recorrido.
3. Confirmar al reemplazar una copia o perder cambios, indicando el destino. Guardar una variación en otro hueco deja intacto el original. Mantener volumen máximo, configuración USB y reloj MIDI fuera del proyecto.
4. Empezar con el transporte parado. Separar el autoguardado de los proyectos; verificar la nueva copia antes de retirar la anterior. Al reiniciar tras un corte debe aparecer la versión anterior o la nueva completa.

**Capacidad estimada.** En esta revisión de fm1-base, desde `PLAT_DATA_LO` (`0x97000`) hasta el [registro circular](flash.md) (`0xC8000`) hay 196 KiB. Con los 24 KiB por copia de Robert caben cuatro proyectos de doble banco (192 KiB). Es un presupuesto preliminar: comprobar ocupación real, datos previos, límites del empaquetado y migración antes de reservar sectores. Para ocho proyectos estudiaría una zona de recambio compartida.

**Companion.** El volcado de 1 MiB ya abarca esa región, pero extraer el proyecto activo no equivale a enumerar las copias guardadas. Añadir listado, extracción por número y verificación independiente. Para los pasos largos de ezuk hay otro detalle: usa tres bits del byte de capa sin cambiar la versión. El lector H1 original pone a cero los índices superiores a `NLAYER` (`core/h1.c`). Identificar el formato y probar la reproducción y exportación con el Companion antes de adoptarlo.

## 3. Segunda fase

- **Deshacer por gesto.** El “Undo” de Robert borra la última capa del instrumento elegido. Preferible el principio de BOB‑OS: un giro continuo cuenta como una edición. Empezar con una toma o captura recuperable y rehacer; no prometer historial ilimitado.
- **Audio.** De Robert, priorizar nivel USB independiente de MASTER y efectos por instrumento. H1 ya recuerda ajustes de FX, pero eso no implica colas independientes. Medir carga, cortes y nivel al superponer instrumentos. Mantener una opción para monitorizar la misma mezcla que se graba.
- **MIDI.** De Doug, separar seguir tempo de obedecer transporte y mostrar `FOLLOWING` o `NO CLOCK`. Su `main` 0.4.0 es USB, sin Bluetooth, y reduce el audio a estéreo. De [danpicton](https://github.com/danpicton/h1/tree/35a2327f), adoptar MULTI opcional: canal por instrumento con programa y controles propios. Ofrecer ocho pistas mono solo como alternativa a cuatro estéreo: se pierde panorama y la octava agrupa el resto.
- **Expresión y sonido.** Probar sensibilidad ajustable con velocidad fija disponible. [Dylanyz](https://github.com/jakehandy/h1/pull/60) es un borrador de presión sin validar en dispositivo. [landgreen](https://github.com/landgreen/h1/tree/6a8e9d2e) personaliza PIP y COZY como PIPPA y HERMOSA. [sterfried](https://github.com/sterfried/h1/tree/3c89ee72) apunta a otro teclado. Menor prioridad que mejorar la edición. De A22 estudiaría automatización con borrado independiente de las notas; de BOB‑OS, parámetros por paso.

## Alcance y comprobaciones

Se contrastaron las ramas públicas de los [18 forks directos](https://github.com/jakehandy/h1/forks) con H1, no solo `main`. vincentc000, tivorreda64, perfectjared, etyrnal, synthi y petersgiles no aportaban cambios propios relevantes en las ramas revisadas. A22 se incluye aparte.

Se compilaron `core/*.c` y cada prueba C por separado en Linux (`cc -std=c99 -O1 -ffp-contract=off`, enlace con `-lm`). **343 comprobaciones correctas en 12 ejecutables**:

| Revisión | Pruebas | Comprobaciones |
|---|---|---:|
| Robert-K `d51f8575` | slots, free, lastlayer, clock, songmode | 137 |
| phixofor `ac04eeab` | capture | 35 |
| ezuk `ed2e4cae` | steplen | 41 |
| pguigli `30531a63` | hush, grid | 35 |
| danpicton `35a2327f` | multi | 44 |
| mogenson `2d53bcf6` | v040, battery | 51 |

Son pruebas de los propios forks sobre el núcleo, no de una integración G1. La ergonomía se ha valorado leyendo los controles y las pantallas. Quedan por comprobar en el FM‑1 la comodidad real, la sensibilidad, el rendimiento de audio y los tiempos de escritura. Las pruebas de BOB‑OS se revisaron sin ejecutarlas.
