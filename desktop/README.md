# FM-1 Companion · Linux

Compila primero el [núcleo con MIDI](../README.md#compilar-el-companion).
Se ha probado con Flutter 3.50.3, Clang, CMake, Ninja, GTK 3 y `aplay`
(`alsa-utils`). Desde `desktop/`:

```sh
flutter pub get
flutter analyze
flutter test
flutter build linux --release
build/linux/x64/release/bundle/fm1_companion
```

Puedes pasar la ruta de un proyecto JSON, una copia ZIP o una imagen BIN
como argumento. Conserva todo el directorio `bundle`: incluye `fm1-h1`
y el motor H1. Recompila el paquete después de cada cambio del núcleo.

* **Descargar FM-1**: selecciona el puerto G1 y una carpeta. Se guarda
  un ZIP antes de convertir la canción a JSON. Puedes cancelar la lectura.
* **Biblioteca y copias** (icono junto a Abrir): añade copias ZIP o BIN
  a una colección y abre la carpeta raíz para consultar todas sus versiones.
  Puedes verificar una copia suelta o simular en memoria la restauración
  de los datos de usuario entre dos capturas G1 compatibles. La identidad
  MIDI identifica la versión de firmware, no un número de serie.
* **Arreglo**: selecciona una capa por nombre o pulsa una celda para cambiar
  su presencia en esa parte. Selecciona la cabecera para mover, duplicar
  o quitar la parte. Solo prevalece sobre SONG y este sobre Silencio.
* **Mezcla**: cambia instrumento, transposición, volumen, K1–4, envolvente,
  LFO o efectos. Para introducir acordes, selecciona STEP, paso y posición.
* **LOOP**: elige una capa y baja a Secuenciador. Pulsa una barra para
  cambiar altura, inicio, duración o velocidad, o para borrarla. Pulsa
  un hueco para añadir una nota. Los ataques naranjas carecen de un final
  inequívoco y se conservan sin edición individual.
* **Escucha**: se renderiza la revisión actual antes de reproducirla.
  Los cambios detienen la escucha. El menú de exportación genera MIDI o WAV.
* **Revisiones**: cada apertura crea una sesión privada persistente en
  `~/.local/share/fm1-companion/`. El botón de carpeta permite recuperar sus
  JSON. Deshacer y rehacer recorren la sesión abierta. Usa **Guardar copia**
  para conservar una versión con nombre propio. Los destinos deben ser nuevos.

La aplicación ejecuta el núcleo Rust en procesos locales sin servidor.
No hay escritura al FM-1. Créditos del motor: `bundle/fm1-h1 credits`.
