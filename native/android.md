# G1 en Android · R2

Cargo usa Python 3 para copiar `../g1/core` y preparar el banco XQ en
`OUT_DIR` con `tools/samples/stage_xq.py`. Para usar otro árbol de G1,
define `G1_SOURCE` con la ruta a su raíz (incluidos `assets/xq` y `tools`).

`bash mobile/build-android.sh x86_64` (o `arm64-v8a`) empaqueta el adaptador
JNI y `libg1_core.so` de la misma compilación. Crear una instancia de
`RenderBridge(activity, flutterEngine.dartExecutor.binaryMessenger)` al
configurar el motor y llamar a `dispose()` al desconectarlo.

```dart
final renderer = G1Render();
final wav = await renderer.prepare(library.root, song.project);
// Pasar el mismo File a escucha y entrega. No moverlo ni borrarlo.
```

En suspensión o al cambiar de revisión llamar a `renderer.cancel()`. Se puede
volver a preparar inmediatamente: la nueva petición espera la muerte del
trabajador y la limpieza anterior. También se puede cancelar esa espera. El
cancelado devuelve `PlatformException(code: 'cancelled')`. Al cerrar, llamar
a `renderer.dispose()`. Canal `fm1/render`; sólo Android.

`filesDir/fm1/render-v1/request-*` contiene el proyecto y parciales. Sólo
viajan por Binder el identificador de directorio y el nombre del resultado.
El proceso privado comprueba el proyecto y verifica formato, cuadros, tamaño
RIFF y SHA-256 aun en aciertos de caché. La clave incluye versión de render,
MASTER, huella de G1 con el banco XQ, arquitectura y bytes del proyecto. El sello se publica
al final. Una pareja incompleta se regenera. Antes y después de preparar,
limitar a 6 WAV y 256 MiB por orden de uso (fecha del sello), excepto los
protegidos: resultado entrante y último WAV entregado por cada `G1Render`
vivo hasta su sustitución o `dispose()`. Mantener el bloqueo de la sesión
durante la entrega; los adjuntos del proveedor están fuera de esta caché.
Antes de crear una petición se retiran directorios propios de más de una
hora sin enlaces, actividad reciente ni ficheros ajenos. Pruebas desde
`mobile/`: `flutter test --no-pub test/render_test.dart`.

El hilo principal del servicio recibe cancelación durante `wav_until` y
fuerza la salida a los 500 ms si sigue vivo. Límites: 15 s para conectar,
15 minutos de trabajo, 5 s esperando desconexión tras respuesta. La respuesta
provoca `unbindService`; el servicio termina su proceso y el puente espera
su muerte. En AVD comprobar con dos proyectos A→B→A, cancelación intermedia
y suspensión que desaparece `:render` entre solicitudes y sigue viva la UI.

Pruebas Linux con un proyecto sintético válido de varios segundos:

```sh
cargo test --locked --lib mobile_render
cargo rustc --locked --lib -- --cfg test
python3 native/android-smoke.py target/debug/libg1_core.so proyecto.json
```

El último ensayo usa Python ≥3.11 y un proceso nuevo por petición. Comprueba
cancelación durante la escritura, creación, reutilización y reparación tras
corromper PCM. No habilita la capacidad móvil en otros sistemas.
