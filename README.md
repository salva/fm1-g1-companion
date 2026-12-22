# G1 Companion

Aplicación independiente para FM-1 con firmware G1. Permite capturar la
flash por USB-MIDI, abrir proyectos, editar LOOP, STEP y SONG, escuchar
la mezcla y exportar MIDI y WAV. El escritorio Linux incluye el actualizador
experimental de G1. El cliente móvil sólo lee el dispositivo.

### Arranque en Forth (G1I4 experimental, por consola)

La primera conversión requiere un fichero explícito. Para preparar un
trabajo sin escribir en el dispositivo y, más adelante, extraer el
arranque de una copia de seguridad G1I4:

```sh
./g1-companion plan firmware.g1update before.zip trabajo --startup ../g1/core/forth/startup.fs
./g1-companion startup copia-g1i4.zip mi-arranque.fs
```

En actualizaciones G1I4 posteriores se conserva el fichero. Usa `--startup`
con `plan` o `update` para sustituirlo por una versión editada. Se comprueban
el programa y sus referencias antes de crear el trabajo. No se puede volver
a G1D4 con este procedimiento. La edición aún requiere una migración completa.

### Núcleo separado G1K4 (solo simulación)

`plan` acepta una copia G1I4 o G1K4 y una plantilla G1K4 si los 59 recursos
y el directorio coinciden byte a byte una vez decodificados. Mantiene los
proyectos y `startup.fs`, salvo edición explícita de este último. Los trabajos
de simulación usan la cabecera `G1Q4`: `verify` admite la lectura simulada
y `update` y `resume` rechazan la instalación. No se admite volver a G1I4.

### Catálogo editable G1C4 (solo simulación)

`plan` y `edit` trabajan sobre una copia G1I4, G1K4 o G1C4 compatible.
El catálogo contiene las carpetas y los nombres visibles. Mover un archivo
no cambia su nombre; los nombres son únicos en todo el volumen y distinguen
mayúsculas. MTP sigue siendo de solo lectura.

```sh
./g1-companion plan c4.g1update before.zip trabajo-c4
./g1-companion edit c4.g1update before.zip cambios.json trabajo-editado
```

Ejemplo de `cambios.json` (rutas de origen relativas al JSON):

```json
[
  {"op":"mkdir","name":"Notas"},
  {"op":"create","name":"sesion.tx","source":"sesion.txt","parent":"Notas"},
  {"op":"rename","name":"Notas","to":"Ideas"},
  {"op":"move","name":"sesion.tx","parent":null},
  {"op":"delete","name":"Ideas"}
]
```

Usa `parent: null` para la raíz. Vacía una carpeta antes de borrarla.
Si renombras una dependencia, cambia también sus referencias en la misma
operación. El trabajo se crea después de validar el conjunto.

Para la variante experimental **Control**, añade `"projects.bc" control`
antes de `engine` en una copia de tu `startup.fs` y pasa ambos archivos:

```sh
./g1-companion plan control.g1update before.zip trabajo-control \
  --startup mi-arranque.fs --control-source ../g1/core/forth/projects.fs
```

Companion compila el fuente Forth y verifica el programa que va a guardar.
Las siguientes migraciones Control lo conservan salvo sustitución explícita.
Los trabajos G1C4 llevan la cabecera de simulación `G1Q4`.

## Compilar el Companion

Necesitas Rust/Cargo, Python 3, un compilador C, ALSA de desarrollo y
el código de G1 en `../g1` (o `G1_SOURCE` con ruta absoluta), incluidos
los submódulos y el banco XQ. Desde la raíz:

```sh
uv sync --locked
cargo build --locked --release --features midir
cargo test --locked --all-features
```

Consulta [Linux](desktop/README.md) y [móvil](mobile/README.md).
Tras compilar Linux, ejecuta `./companion`. El actualizador del paquete
necesita Python 3 con `mido` y `python-rtmidi` en su entorno; para usar
el entorno local ejecuta `uv run ./companion`. Los lectores GFP1 se
compilan con la aplicación. `g1-core credits` muestra licencias y muestras.

## Copias y edición

Se aceptan ZIP verificados de G1 (protocolo 1, mapas 2, 3 y 4) y proyectos
JSON `g1.profile = G1W1`. Un ZIP contiene `flash.bin` de 1 MiB,
`manifest.json` y `manifest.sha256`. Se verifican identidad, CRC32 y SHA-256
antes de extraer las publicaciones GFP1. La clave 0 contiene la sesión
actual y las claves 1–32 los proyectos guardados. La selección de sonido
opcional se conserva en `g1.sound_id`. La reproducción usa el banco XQ
compilado, sin ejecutar extensiones nativas de la copia.

```sh
target/release/g1-core songs list captura.zip
target/release/g1-core project captura.zip cancion.json
target/release/g1-core export cancion.json cancion.wav
```

Consulta [Biblioteca](docs/CATALOG.md), [ABI](docs/ABI.md) y
[actualizaciones](docs/UPDATES.md). Las firmas internas de los registros
musicales y los símbolos del sintetizador proceden de G1 y se conservan
por compatibilidad con los datos del instrumento.
