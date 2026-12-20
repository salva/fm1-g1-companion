# FM‑1 H1 Companion

Herramientas locales para preservar y reproducir música del M‑VAVE FM‑1 con H1:

* **[FM-1 Companion para Linux](desktop/README.md)** (Flutter): descarga,
  biblioteca de tomas, edición por capas, arreglo SONG, STEP, historial
  con ramas, escucha A/B, simulación offline y exportación MIDI y WAV.
* **[Estudio móvil](mobile/README.md)** (Flutter + FFI): biblioteca privada,
  edición con ramas, mezcla, escucha H1 y exportación MIDI, WAV y JSON.
  Probado en Linux (interfaz y núcleo) y en el
  [emulador Android 15](docs/ANDROID.md), pendiente en teléfono físico.
* **`fm1-h1` (Rust + C):** identifica H1/G1, descarga la flash de G1 por
  USB‑MIDI y extrae canciones de imágenes locales con el motor de H1.
* **`fm1` (Python):** descarga el bucle activo por USB‑MIDI y permite
  una preescucha genérica. La captura del bucle no incluye el arreglo SONG.

Documentación: [requisitos](docs/SPEC.md) · [arquitectura](docs/ARCHITECTURE.md) ·
[plan de implementación](docs/PLAN.md) · [decisiones tecnológicas](docs/IMPLEMENTATION-DECISIONS.md).

Diseño del estudio: [casos de uso](docs/USE-CASES.md) · [interfaz](docs/UI.md) ·
[maqueta HTML local](docs/studio.html) (ilustrativa, sin sonido).

Guías: [descargas y recuperación](docs/TRANSFER.md) · [biblioteca](docs/CATALOG.md)
· [transporte](docs/TRANSPORT.md) · [fidelidad](docs/FIDELITY.md) ·
[simulación de datos o sólo canción](docs/SIMULATION.md).

## Compilar el Companion

En Linux, con Git, Rust/Cargo (probado con 1.93) y compilador C99. Si falta
`repos/h1`, obtener el motor fijado por `build.rs` en un checkout nuevo:

```sh
git clone --no-checkout https://github.com/jakehandy/h1.git repos/h1
git -C repos/h1 checkout --detach 144e131c909aeb47dbd3bfa72fbbc2de2a3383e9
```

Si ya existe ese checkout, empezar aquí. No se necesitan los submódulos del
firmware. El motor queda enlazado en el binario: una vez compilado no se
requieren el checkout, Python ni conexión a Internet.

```sh
cargo build --locked --release --features midir
```

La función `midir` requiere ALSA en Linux (`pkg-config` y `libasound2-dev`
en Debian/Ubuntu). Omitir `--features midir` para compilar solo las funciones
offline.

Después de [compilar la interfaz Linux](desktop/README.md), inicia el
editor con `./companion` o `./companion backups/toma.json`.

## Descargar y trabajar con la canción

Con G1 detenido y después del autoguardado, `capture` guarda primero una
copia privada de la flash y convierte la canción vigente a un
[proyecto JSON autónomo](docs/PROJECT.md). Usa nombres nuevos en cada captura.

```sh
fm=./target/release/fm1-h1
"$fm" capture backups/toma.zip backups/toma.json
"$fm" inspect backups/toma.json
"$fm" play backups/toma.json
"$fm" export backups/toma.json backups/toma.mid
"$fm" export backups/toma.json backups/toma.wav
```

Si ya tienes la copia, basta con `"$fm" project backups/toma.zip backups/toma.json`.
Puedes mover el JSON solo a otro ordenador con el Companion. Para DAW y
secuenciadores usa `.mid`; para compartir el sonido del motor H1 usa `.wav`.

Ejemplo de edición local de LOOP: subir dos semitonos la primera capa y
poner su primer control en 70. Los controles se numeran del 1 al 4.

```sh
"$fm" edit backups/toma.json backups/mezcla.json --layer 1 --transpose 2 --knob 1 --value 70
"$fm" play backups/mezcla.json
```

### Ver y escuchar la canción en el navegador

Con el binario compilado y `uv`, genera una vista local en una carpeta nueva:

```sh
uv run python tools/preview.py backups/toma.json backups/vista
```

Abre `backups/vista/index.html`. Pulsa ▶ para escuchar la mezcla, selecciona
una columna para saltar a otra parte o una pista para consultar sus controles.
La carpeta incluye el proyecto y sus exportaciones MIDI y WAV. La vista es
de consulta y funciona sin servidor. Genera otra carpeta tras editar.

### Editar el secuenciador STEP

`sequence` configura el patrón. `step` activa STEP y coloca, sustituye o
borra una nota sin cambiar las notas de LOOP. Ejemplo de acorde en el primer
paso, usando dos de las ocho posiciones disponibles:

```sh
"$fm" sequence backups/toma.json backups/base.json --mode step --bars 1 --grid 16 --tempo 120 --swing 25
"$fm" step backups/base.json backups/nota.json --step 1 --note 60 --velocity 96
"$fm" step backups/nota.json backups/acorde.json --step 1 --slot 2 --note 64
"$fm" inspect backups/acorde.json
"$fm" export backups/acorde.json backups/acorde.mid
"$fm" export backups/acorde.json backups/acorde.wav
"$fm" step backups/acorde.json backups/una.json --step 1 --slot 2 --clear
"$fm" sequence backups/acorde.json backups/vuelta.json --mode loop
```

Los pasos y posiciones de la CLI empiezan en 1. `--slot` vale 1 por
defecto. La nota usa el instrumento actual salvo que indiques una capa
existente con `--layer`. Para transponer una capa del patrón usa `edit`
en modo STEP. `inspect` muestra la longitud efectiva en `pasos_activos`.

## Consultar la versión y descargar por USB‑MIDI

```sh
fm=./target/release/fm1-h1
"$fm" ports
"$fm" info
"$fm" dump backups/flash.zip
"$fm" verify backups/flash.zip
"$fm" extract backups/flash.zip backups/cancion.zip
```

`ports` enumera pares MIDI sin transmitir. `info` obtiene la identidad del instrumento, incluida la versión cuando
está disponible. Si hay varios puertos, indicar por ejemplo `--port 'G1 FM-1'`.
`dump` requiere [G1](firmware/g1/README.md). Dejar el instrumento en reposo
sin grabar ni reproducir, esperar al autoguardado y no tocar el panel durante
la lectura. Ctrl+C cancela `capture` o `dump` durante la transferencia y
libera la sesión de G1. El destino se publica tras comprobar cada página, el CRC final
y la relectura del archivo. H1 original permite capturar el bucle mediante
`fm1 backup`, pero no la flash por este protocolo.

## Extraer la canción de una imagen local

Como entrada se admite el `.bin` de **1 MiB** de [M‑Flasher](https://github.com/jvitkauskas/m-flasher)
con su `.json` homónimo al lado, un ZIP que contenga ese par o un ZIP de
imagen creado mediante `dump` o `import`. Sustituye las rutas por las tuyas.
Para la primera copia antes de cambiar de firmware, véase [preservación inicial](docs/PLAN.md#p0).

```sh
fm=./target/release/fm1-h1
"$fm" verify backups/flash.zip
"$fm" import backups/flash.zip backups/imagen.zip
"$fm" inspect backups/imagen.zip
"$fm" export backups/imagen.zip backups/cancion.mid
"$fm" export backups/imagen.zip backups/cancion.wav
"$fm" play backups/imagen.zip
```

`import` archiva todos los bytes de la flash junto con un manifiesto y sus
sumas de comprobación. Conserva aparte los originales de M‑Flasher: el nuevo
manifiesto solo copia metadatos seleccionados. Si falta el JSON todavía se
puede importar el binario, pero la primera referencia de integridad será la
de la importación. `verify` exige una referencia. Un tamaño o SHA‑256
incorrectos detienen la operación. Los destinos existentes no se reemplazan.

`extract` genera un **ZIP de canción**, distinto del ZIP de imagen:

| Archivos | Contenido |
|---|---|
| `state.h1h1`, `loop.h1lp`, `song.h1sg`, `loop-song.bin` | Estado y registros originales; el último concatena bucle y canción para `h1_loop_load`. |
| `loop.syx`, `loop.mid` | SysEx reconstruido, compatible con la CLI Python, y una vuelta de todas las capas. |
| `cancion.mid` | Arreglo con partes SONG, solo y mute. No incluye timbres ni efectos. A partir de 15 pistas se reutilizan canales. |
| `cancion.wav` | Una vuelta del arreglo con H1, MASTER al máximo, estéreo de 24 bits a 44,1 kHz, sin cola adicional. |
| `cancion.json`, `SHA256SUMS` | Datos musicales, procedencia, versión del motor y sumas de los archivos. |

`play` genera el WAV en un temporal y lo reproduce con `aplay` (paquete
`alsa-utils`). `credits` muestra la licencia MIT del motor y créditos de
muestras. Cada ejecución de la CLI renderiza una canción por el estado global
del motor C.

## Biblioteca de canciones

```sh
fm=./target/release/fm1-h1
"$fm" library add backups/biblioteca FM1 backups/flash.zip
"$fm" library list backups/biblioteca
"$fm" songs list backups/flash.zip
"$fm" songs extract backups/flash.zip actual backups/actual.zip
```

Cada colección guarda una imagen por SHA‑256 de la flash. Reimportar los
mismos bytes conserva el primer manifiesto. `library list` reconstruye el
catálogo desde los ZIP, informa de entradas dañadas y sigue con las demás.
Los archivos de la biblioteca se pueden usar directamente como entrada.

`songs list` muestra la canción vigente en el momento de la copia, con su
tempo, compás, capas, instrumentos y arreglo. Para conservar una canción
antes de empezar otra, guarda una copia con `dump` y añádela a la biblioteca.
El registro circular del FM‑1 es interno y no equivale a una lista de canciones.

**Compatibilidad actual:** selección del estado A/B v9 y registro circular
vigente con H1LP v2 y H1SG de 2352 bytes. Reproducción y extracción para
LOOP y STEP con o sin SONG. En el ZIP de extracción, `cancion.mid` y
`cancion.wav` siguen el modo activo; `loop.mid` y `loop.syx` siguen
representando exclusivamente el bucle. Se pueden archivar imágenes
sin perfil musical reconocido. No se escribe en el FM‑1.

## Descargar solo el bucle por USB‑MIDI

Con Python 3.10+ y [uv](https://docs.astral.sh/uv/), desde este directorio:

```sh
uv run fm1 ports
uv run fm1 backup --port 'h1 FM-1' backups/toma-01.syx
uv run fm1 inspect backups/toma-01.syx
```

También se puede instalar con `python -m pip install .` en un entorno virtual y
usar `fm1` directamente. En Linux se necesita el secuenciador ALSA. Conecta el
FM‑1 como dispositivo USB, cierra la toma y evita grabar durante la descarga.
Elige un texto que identifique una sola entrada y una sola salida. Sin ruta de
destino se crea `backups/h1-AAAAMMDD-HHMMSS.syx`.

`backup` envía únicamente `F0 7D 68 31 4C F7` (exportación de bucle de H1 desde
0.3.1). Conserva las tramas originales H/D/E tras verificar la secuencia de
bloques, la longitud y el CRC‑32 del bloque H1LP. El CRC del firmware no cubre
la cabecera de metadatos. Si H1 cancela el envío o falta algún bloque, repite
la descarga. Los comandos no sobrescriben archivos. Usa un sistema de archivos
que admita enlaces duros, por ejemplo ext4.

**Conserva el `.syx` también en otro soporte.** `backups/` está excluido de Git.
La copia contiene eventos, tempo, compás y metadatos de capas. No es una imagen
restaurable del instrumento. La petición no devuelve el arreglo SONG, el patrón
STEP ni todos los ajustes de sonido. En el código de H1, `core/h1.c` separa
`h1_loop_export()` del registro `h1_song()` (H1SG). Para preservar la canción
completa hará falta ampliar la interfaz SysEx; no hay restauración en esta CLI.

El diseño de la futura [transferencia de flash](docs/flash.md) deja los permisos
en el firmware y la interpretación de las imágenes en el Companion.

## Preescuchar o exportar un `.syx` con Python

```sh
uv run fm1 export backups/toma-01.syx backups/toma-01.mid
uv run fm1 play backups/toma-01.syx
uv run fm1 export backups/toma-01.syx backups/toma-01.wav
```

El MIDI tipo 1 guarda una vuelta a 96 pulsos por negra, con pistas por capa
y por instrumento para eventos sin capa. `play` y WAV necesitan TiMidity++
con un banco de sonidos configurado (en Debian/Ubuntu, `sudo apt install timidity freepats`).
Son una preescucha sintetizada en el ordenador: no reproducen los timbres,
efectos ni la mezcla del H1. No se usa la interfaz de audio USB.

## Pruebas

```sh
cargo test --locked
uv run python -m unittest discover -s tests
uv run fm1 inspect tests/fixtures/export.syx
```

La captura de prueba procede de `tests/export.txt` del simulador H1
(`144e131`): 51 notas en tres pistas a 112 BPM. Para regenerarla desde el
checkout `repos/h1`, ejecuta `./build.sh --host` y después
`app/build/host/h1_host tests/export.txt DIRECTORIO_VACÍO`. Las pruebas de
Rust generan imágenes sintéticas sin datos del usuario.
