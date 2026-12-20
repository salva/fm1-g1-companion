# U4 · Banco independiente de PCM y MIDI

En Linux x86‑64, el WAV de la CLI y el archivo entregado al reproductor
coincidieron **muestra a muestra después de MASTER** con H1 original para
la canción real y la revisión editada. MIDI y audio coinciden también con
Solo en una capa sin eventos. El WAV del prototipo antiguo sigue difiriendo
de la referencia actual. `h1_init` solo no reinicia el DSP.

## Repetir

Desde la raíz, con Python ≥3.12 (`wave` con PCM extensible), Git, `cc`,
glibc, `repos/h1` con el objeto Git indicado abajo y la CLI ya compilada:

```sh
export TMPDIR=/home/salva/g/ml/tmp
python3 tools/fidelity.py
python3 tools/fidelity.py --real backups
```

La primera orden usa sólo vectores sintéticos; la segunda añade las pruebas
privadas. `--cli RUTA` sustituye `target/release/fm1-h1`. No hay descargas,
compilación de Rust ni acceso al instrumento. El proceso crea un directorio
privado temporal, también para los WAV de escucha. No distribuir capturas
ni derivados. El modo real requiere este material local, en lectura:

* `g1-0.1.0/{original-h1.json,proyecto.wav,proyecto.mid}`;
* `h1-20261219-195754/cancion/{state.h1h1,loop.h1lp,song.h1sg,cancion.wav,cancion.mid}`.

Código distinto de cero: fallo de una comprobación o requisito de ejecución.
Hay dos **diagnósticos informativos**: WAV del prototipo y reinicio simple
con `h1_init`. La recarga completa de la biblioteca y los casos de Solo
son comprobaciones obligatorias.

## Referencias y criterios

* `tools/fidelity.py` obtiene `core/` y la función `app_render` de `app/app.c`
  directamente de `144e131c909aeb47dbd3bfa72fbbc2de2a3383e9` con `git show`.
  `tools/h1_reference.c` compila esas fuentes C99 a `-O2 -fno-fast-math
  -ffp-contract=off` sin ABI Rust ni `native/render.c`. Desactiva medición de
  CPU y pistas USB. Intercepta `h1_render` para guardar PCM24 LE estéreo antes
  de la ganancia y recoge la salida de `app_render` después. Rechaza muestras
  fuera de rango. MASTER 1000/1000, Q12 4096, con MAX VOL y suavizado de H1.
* Reloj de escritorio: 44.100 frames/s, bloques de 256 y último parcial;
  `h1_frame` al cruzar cada 735 frames, milisegundos enteros. Duración esperada
  calculada desde la partitura redondeando hacia arriba a frame completo.
  Corte al final de la última vuelta, sin prolongar las colas. En este host:
  cero frames y cero LSB de tolerancia. Se reabre el WAV y se compara todo su
  PCM, no la cabecera RIFF. `play` recibe un `PATH` privado con un doble de
  `aplay` que copia el archivo. No mide DAC, altavoz, latencia, reloj de la
  interfaz, Flutter ni el transporte tras empezar la reproducción.
* El lector SMF en Python no usa `midly`, la CLI como decodificador ni el
  cliente heredado. Lee tipo 1, PPQ 96, VLQ, running status, metaeventos,
  nombres, canales, ataques y cierres. Comprueba final del conductor, tempo,
  compás y orden de eventos por pista; normaliza sufijos de nombres antiguos
  y acepta su marcador END. Para el tema real expande eventos H1LP y máscaras
  H1SG; para STEP usa tiempos esperados independientes. No es un lector SMF
  general. Una tecla ya activa se cierra al redisparar; notas pendientes se
  cierran al final de cada vuelta. No recupera emparejamientos ambiguos,
  timbres, mezcla, FX ni arpegiador. El canal 10 se reserva y el 16.º grupo
  reutiliza el canal 1: posible colisión en un DAW.

## Evidencia local · 2026-12-20

Prueba completa tras corregir Solo con GCC 15.2, glibc 2.43, Python 3.14.4,
CLI `0.1.0` release sin `midir` en directorio aislado
(SHA‑256 del ejecutable `a359cddd64dd89f7f1f45fdcb38ce8574f4a09791affcf9da45b5caeaf5480cb`).
Los prefijos de huella de la tabla son del PCM posganancia, no del archivo.

| Prueba real · 120 BPM, 4/4, cinco capas, diez partes | Ataques SMF | Frames | SHA‑256 (16 hex) |
|---|---:|---:|---|
| A · original | 329 | 1.764.000 | `18842865b39a61da` |
| A + nota | 337 | 1.764.000 | `1c34a059311a4f26` |
| B · nota y K1 juntos | 337 | 1.764.000 | `09a0d0727551af29` |
| A reabierta | 329 | 1.764.000 | `18842865b39a61da` |

* Los componentes separados son idénticos a los del proyecto. LOOP: 768 ticks,
  56 ataques; `editor-info` indica 46 liberaciones inequívocas y 10 ambiguas.
  Para B, `revise` añade en capa 1 la nota 71 a 48, duración 20, velocidad 77
  y cambia K1 de 20 a 70 en la misma revisión. El banco inserta los dos eventos
  en H1LP y cambia el control en H1SG por separado del adaptador. Ocho partes
  incluyen esa capa. Sólo K1 cambia el PCM entre las dos ediciones; MIDI idéntico.
* Se verifica rechazo de compás incompatible sin publicar WAV y se vuelve a A.
  Se interrumpe `play` de B por SIGTERM con al menos 64 KiB de WAV temporal,
  antes de `aplay`. A vuelve a dar MIDI y PCM idénticos; JSON original intacto.
  Esto prueba reapertura y aislamiento por proceso, no deshacer gráfico ni la
  carrera de cancelación tardía tras entregar el audio.
* Coinciden los eventos de ambos MIDI archivados y el PCM de `proyecto.wav`.
  `cancion.wav` del prototipo difiere desde el frame 113 (índice desde cero);
  tampoco es idéntico al PCM anterior a MASTER. Causa sin determinar.

### Vectores sin captura

* 7/8, 1/8, swing 100, siete pasos, último añadido por `step` sin capa.
  Cada vuelta vuelve a 64,32/31,68 ticks alternos; dos vueltas de 352,32
  dan 704,64 → 705 ticks en MIDI y 161.847 frames a 120 BPM. Se comprueban
  también cierres al 85 % del paso y preescucha.
* 7/8, 1/32, 150 BPM, 128 compases pedidos → dos efectivos, 56 pasos.
  Acorde en el último con dos capas COZY 8 y una posición sin capa; al acortar
  a un compás el MIDI queda sin notas y el PCM coincide con un patrón vacío
  de control durante ese intervalo. Ampliar restituye SMF y PCM. Otro vector
  fuerza 16 pistas y dos grupos de ocho ataques simultáneos.
* LOOP y STEP secos, sin arpegiador: cambiar la altura sin capa modifica PCM.
  Con Solo ajeno, parte sin capas o mute, la mezcla coincide con sólo esa
  nota. SONG prevalece sobre mute. Sin capas activas suenan ambas notas y
  el PCM coincide con dirigirlas al instrumento actual. Para que el Solo
  exista al cargar, su capa conserva un paso oculto.
* **Regresión obligatoria** `loop-unused` y `step-unused`: quitar también ese
  paso deja la capa 2 en Solo sin eventos en ningún patrón. Aunque ambas capas
  estén marcadas en SONG, sólo queda la 1 en `SONG.capas_por_parte`. Se exige
  el PCM del dúo y el SMF exacto: 55 en capa 1 y 73 sin capa. Con sólo una
  liberación LOOP de la capa 2 (`loop-release`, `step-release`) o con el paso
  oculto, Solo vuelve a actuar: se oye y se exporta únicamente la 73.

### Estado efectivo y proyecto editable

`editor-info` e `inspect` incluyen el booleano `capas[].efectiva`. Cruzar
`capa` con `music.layers[].id`, no con la posición de la fila. Significa que
H1 conserva esa capa y sus ajustes al cargar, no que sea audible ahora. Puede
ser `true` con `notas: 0`, con capas globalmente desactivadas o con mute.
`false` excluye sus controles de mezcla y Solo. El JSON editable mantiene
la capa, sus ajustes y pertenencias originales; al recuperar eventos se
recalcula el informe. El banco coteja `music` íntegro con la entrada.

El cálculo sigue `song_tidy`, `eng_loop_load` y `layers_tidy`: en LOOP
cuentan ataques y liberaciones con `part` coincidente. Una referencia
discordante pierde su capa. Un hueco puede recuperar instrumento de LOOP
sin heredar controles descartados. En STEP basta el ID de una posición
ocupada entre las 512, incluso oculta; al dispararla se comprueba aparte
el instrumento. Se consideran ambos patrones con independencia del modo.
Las máscaras siguen el orden de `lay_hush_set` después de esa carga.

### Reinicio C dentro de un proceso

Para A sintética → B sintética → A y para las dos revisiones reales, se
ejecutó B completa, interrumpida tras 12.345 frames o con registro rechazado
por `h1_loop_load`. En los seis ensayos, llamar de nuevo a `h1_init` y cargar
ambos blobs produjo diferencias desde el **frame 0**, tanto antes como después
de MASTER. Reiniciar sólo `gain_now` no bastaría.

`tools/h1_reload.c` repite las secuencias sin salir del proceso, descargando
con `dlclose` y volviendo a cargar con `dlopen` una biblioteca privada que
contiene **todo** el motor y `app_render`. Ambas A coinciden íntegramente en
los dos puntos de medida en los seis ensayos. Es evidencia local con una sola
referencia al módulo, sin hilos ni callbacks vivos. No demuestra descarga
efectiva en otros cargadores ni reinicio en Android/iOS o con enlace estático.
Mantener el aislamiento de la CLI; faltan tolerancias y ensayos por plataforma
antes de certificar paridad móvil.
