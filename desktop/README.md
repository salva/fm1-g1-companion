# G1 Companion · Linux

Compila primero el [núcleo con MIDI](../README.md#compilar-el-companion).
Se ha probado con Flutter 3.50.3, Clang, CMake, Ninja, GTK 3 y `aplay`
(`alsa-utils`). Desde `desktop/`:

```sh
flutter pub get
flutter analyze
flutter test
flutter build linux --release
build/linux/x64/release/bundle/g1_companion
```

Puedes pasar la ruta de un proyecto JSON (`g1.profile` = `G1W1`) o una copia
ZIP de G1 como argumento. Conserva todo el directorio `bundle`: incluye
`g1-core` y el actualizador `g1-companion`. Recompila tras cambiar el núcleo.

* **Descargar del FM-1**: selecciona el puerto para consultar el firmware.
  Elige sólo copia o copia + proyecto y una carpeta. Se vuelve a verificar
  el ZIP en disco antes de convertir la canción a JSON. Puedes cancelar
  la lectura y decidir al final si quieres abrir el resultado. Si se cierra
  la ventana, «Recuperar capturas» reconcilia los archivos sin tocar MIDI.
* **Biblioteca y copias** (icono junto a Abrir): importa por lotes ZIP
  o JSON a una [colección](../docs/CATALOG.md). Selecciona dos tomas para
  comparar imágenes o escuchar A/B. «Verificar copia» comprueba un ZIP suelto.
* **Actualizar firmware G1** (en Biblioteca y copias): elige el archivo
  `.g1update` y dónde crear la carpeta de recuperación. Conecta sólo la
  unidad de destino, espera al autoguardado y confirma. El actualizador
  hace una copia, instala y verifica. No desconectes el equipo. La aplicación
  bloquea el cierre durante la operación y registra el progreso y la ruta
  de recuperación en `~/.local/share/g1-companion/updates/run-*/progress.log`.
* **Reanudar actualización**: si se interrumpió la instalación, selecciona
  la carpeta de recuperación original y confirma la escritura en la misma
  unidad. Se reutiliza el paquete guardado; los cambios posteriores a la
  copia pueden perderse.
* **Arreglo**: selecciona una capa por nombre o pulsa una celda para cambiar
  su presencia en esa parte. Selecciona la cabecera para mover, duplicar
  o quitar la parte. Solo prevalece sobre SONG y este sobre Silencio.
* **Sonido**: el inspector de la capa está a la derecha o en «Sonido» si
  la ventana es estrecha. Arrastra K1–4 verticalmente, usa ↑/↓ o pulsa
  para escribir el valor. También permite transponer y editar ENV y LFO.
* **Mezcla**: ajusta los canales y los efectos de la mezcla.
* **Historial y ramas** (reloj junto a Rehacer): vuelve a cualquier revisión.
  Editar desde un punto anterior conserva las otras ramas; si hay más de una,
  Rehacer permite elegir. «Recuperar sesión» al inicio o desde Biblioteca
  recupera el árbol y verifica la huella de la versión elegida antes de abrir.
  Si se pierde el índice se consulta el último árbol de ediciones guardado;
  un JSON aislado se puede importar como documento independiente. Los nombres
  locales y el árbol no viajan en el JSON.
* **Pasos · STEP**: elige una página de 16 pasos y una de las ocho posiciones
  compartidas. Cada posición admite una capa o el instrumento actual.
  Cambiar de pestaña no cambia el patrón activo. Para editar el otro
  patrón, pulsa «Activar … para editar».
* **Notas · LOOP**: elige una capa y pulsa una nota o su barra de velocidad para
  cambiar altura, inicio, duración o velocidad, o para borrarla. Pulsa
  un hueco para añadir una nota. Los ataques naranjas carecen de un final
  inequívoco y se conservan sin edición individual.
* **Escucha**: se renderiza la revisión actual al reproducir por primera vez.
  Pulsa el reloj para ir a una parte o la regla para buscar; el icono de
  repetición delimita un intervalo sólo de escucha. Las ediciones detienen
  la reproducción. Biblioteca → A/B permite comparar con la revisión anterior.
  Ctrl+E abre el resumen y las opciones de exportación MIDI y WAV.
  Atajos: Ctrl+O abrir, Ctrl+S guardar copia, Ctrl+Z deshacer,
  Ctrl+Mayús+Z rehacer y espacio para reproducir/pausar fuera de controles.
* **Revisiones**: cada apertura crea una sesión privada persistente en
  `~/.local/share/g1-companion/`. Historial → Ver carpeta permite recuperar sus
  JSON. Deshacer y rehacer recorren la sesión abierta. Usa **Guardar copia**
  para conservar una versión con nombre propio. Los destinos deben ser nuevos.

La aplicación ejecuta el núcleo Rust en procesos locales sin servidor.
Créditos del motor: `bundle/g1-core credits`.

Para incluir el ensayo de la canción privada de referencia (120 BPM, 329
ataques en SONG) al ejecutar `flutter test` desde `desktop/`, define
`G1_TEST_CLI="$PWD/../target/release/g1-core"` y
`G1_TEST_PROJECT="/ruta/a/cancion.json"`. La prueba trabaja
en una sesión temporal y comprueba la huella del original.
