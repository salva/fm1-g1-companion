# R4 · Dispositivo Android (M06–09)

La versión pública sólo enumera: `MidiManager`, USB MIDI 1.0 de bytes,
sin abrir puertos, pedir acceso USB directo ni enviar SysEx. En Linux se
muestra la guía. Sólo para la compilación de ensayo se pasa explícitamente
`--dart-define=FM1_G1_LAB=true` a Flutter. No habilitarlo en distribución.

1. Alimentar el instrumento, conectar el adaptador USB host y un cable de
   datos. Cerrar otras aplicaciones MIDI. Actualizar y elegir ID, entrada
   y salida del mismo aparato. Si hay duda, aislar una unidad.
2. Consultar identidad. Una respuesta corta no prueba la versión. Sin G1
   `READ` v1, 1 MiB y páginas de 256 bytes, usar una copia existente o la
   guía externa de primera copia (UC46). Un bucle no sustituye la imagen.
3. Detener reproducción, esperar autoguardado. Elegir **Sólo copia** o
   **Copia + proyecto**. Se vuelve a identificar con token nuevo. Se copia
   flash persistida, no RAM. Se puede cambiar de pestaña dentro de la app.
   Atrás permite esperar o cancelar; no suspender ni desconectar.
4. Los bytes completos todavía requieren `E` confirmado y CRC32. Rust
   escribe en un directorio oculto, sincroniza, reabre el ZIP y compara
   manifiesto, SHA-256 e imagen antes de renombrar a
   `take-<milisegundos>-<único>/captura.zip`. `captured(file, withProject)`
   se entrega tras el cierre; un fallo posterior de proyecto permite
   reabrir el ZIP en Biblioteca. Dispositivo compara las dos últimas
   imágenes de la sesión por SHA-256, no por ZIP ni nombre de puerto.

## Fronteras y recuperación

`src/g1.rs` comparte identidad, codificación, validación y `read_session`
con escritorio. Sólo el adaptador de escritorio requiere `midir`.
`src/g1/mobile.rs` añade `fm1_g1_step` privado e independiente de ABI v1.
Un trabajador, una petición en vuelo, canales de capacidad uno. Dart mueve
tramas entre el trabajador y `fm1/midi`; Kotlin limita el envío a las dos
consultas e `I/B/R/E/A`. `MidiFrames` reensambla hasta 320 bytes y aborta
al saturar 16 tramas. Rust correlaciona y valida respuestas de hasta 312.
Plazo monotónico de 1 s por intento; `I/B/R` hasta tres, `E/A` sólo uno.

Ante fallo se intenta `A`; Kotlin conserva la trama de aborto para el
cierre nativo sin Flutter. Si falta confirmación bloquea reapertura 5,1 s,
también de forma conservadora al iniciar proceso. El cierre nativo libera
ambos puertos y dispositivo; el bloqueo no excluye otras aplicaciones.
Suspender invalida la selección. `.g1-session` recuerda operación y PID:
al volver tras caída se señalan tomas por revisar y sólo se retiran
temporales propios reconocibles de otro proceso de la app. Sin reanudación
automática; actualizar y volver a elegir el par.

## Comprobaciones sin placa

* `cargo test --lib g1` y `cargo test --lib --features midir g1` (ALSA en
  Linux): doble de 4096 páginas, trama dañada, token/página, retirada,
  cancelación, pérdida de `E`, CRC final, relectura y cierre de identificador.
* Desde `mobile/`: `flutter test --no-pub test/device_test.dart` y
  `flutter test --no-pub --dart-define=FM1_G1_LAB=true test/device_test.dart`.
  Verifican Linux sin canal, bloqueo público, permiso denegado y retirada.
* Compilar `Midi*.kt` directamente con Kotlin/JVM, `android.jar` API 36 y
  `flutter.jar`; incluir `mobile/test/MidiFramesTest.kt` y ejecutar
  `com.example.fm1_mobile.MidiFramesTestKt` con la biblioteca estándar.

Pendiente: AVD sin dispositivo, API mínima y placa de ensayo ARM64. Repetir
M06–10 y P3: comparar dos imágenes independientes en reposo, probar
retirada, ocupación, permisos, bloqueo, muerte del proceso y caducidad;
comprobar nueva lectura y autoguardado tras reiniciar antes de habilitar.
