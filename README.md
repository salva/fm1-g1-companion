# FM‑1 H1 Companion

CLI local para guardar el **bucle activo** de un M‑VAVE FM‑1 con firmware H1
mediante USB‑MIDI. No requiere instalar otro firmware ni acceder al almacenamiento
USB. Probada en Linux con un FM‑1 y con el simulador de H1.

Documentación: [requisitos](docs/SPEC.md) · [arquitectura](docs/ARCHITECTURE.md) ·
[plan de implementación](docs/PLAN.md) · [decisiones tecnológicas](docs/IMPLEMENTATION-DECISIONS.md).

## Primera copia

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

## Escuchar o exportar sin conectar el FM‑1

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
uv run python -m unittest discover -s tests
uv run fm1 inspect tests/fixtures/export.syx
```

La captura de prueba procede de `tests/export.txt` del simulador H1
(`144e131`): 51 notas en tres pistas a 112 BPM. Para regenerarla desde el
checkout opcional `repos/h1`, ejecuta `./build.sh --host` y después
`app/build/host/h1_host tests/export.txt DIRECTORIO_VACÍO`. La CLI no depende
del checkout del firmware.
