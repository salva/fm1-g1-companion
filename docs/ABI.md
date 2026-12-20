# U5 · ABI C v1 y ensayo móvil

Prototipo **offline**. [Cabecera](../include/fm1.h), [implementación](../src/abi.rs)
y [consumidor Dart FFI](../mobile/lib/abi.dart). El proceso Flutter llama a
Rust directamente. No necesita instalar la CLI, Python ni un servidor.

## Contrato de vida

1. Comprobar `fm1_abi_version() == 1` antes de resolver los símbolos `fm1_v1_*`.
   Cambios incompatibles requieren otro prefijo. `open(path, length)` copia
   la ruta absoluta UTF-8 (1–4096 bytes sin NUL) y devuelve ID positivo o
   error negativo. Usar un archivo local regular, privado e inmutable hasta
   el cierre. La ruta se copia al entrar; el trabajador lee el contenido después.
   Un solo trabajo por biblioteca, incluso si ya terminó, hasta `close`.
2. `poll(id)` consulta un estado, no consume una cola. `RUNNING` (0) o
   `CANCELLING` (3) implican volver a consultar. `DONE` (1), `CANCELLED` (2)
   o error negativo son terminales estables para un ID abierto. `cancel(id)`
   devuelve el estado: gana si aún no se publicó el terminal al consultar.
   Es cooperativo entre fases; no interrumpe una lectura bloqueada.
3. Sólo tras `DONE`, `read(id, kind, NULL, 0)` devuelve la longitud. Repetir
   con memoria escribible del llamador y esa capacidad. Devuelve bytes
   copiados, sin terminador. Si falta espacio devuelve `SMALL` sin escribir.
   Es posible repetir la lectura. No se transfieren punteros Rust ni hay que
   mezclar asignadores. El cliente debe garantizar punteros y longitudes válidos.
4. `close(id)` solicita parada, espera al hilo y libera resultados incluso
   tras error; 0 indica cierre correcto. No descargar la biblioteca antes.
   Dart espera el terminal y cierra en `finally`. El ID anterior queda inválido.
   Los pánicos recuperables se traducen a `INTERNAL`; no se admite `panic=abort`.

Errores: `-1` argumento, `-2` ocupado o sin resultado disponible, `-3` ID
desconocido, `-4` entrada/lectura/integridad, `-5` conversión o validación
musical, `-6` exportación, `-7` capacidad, `-8` interno. No interpretar texto
de diagnóstico ni exponer rutas o componentes en mensajes de error.

## Datos

Entradas `.json` (`song/1`), `.zip` o `.bin` vía `Image::open` (incluye
comprobación del JSON vecino si existe para BIN). `project::convert` y
`RenderInput::build` validan el documento; el trabajo prepara en memoria:

| `kind` | Resultado |
|---|---|
| 1 `INFO` | JSON UTF-8 `{v:1, origin, song, attacks, tracks}`. `origin`: `project`, `image_checked` o `image_unchecked`. `song` es `musical_info()` con modo, BPM, compás, duración en segundos, capas y partes. Pistas incluye la de tempo. |
| 2 `PROJECT` | JSON UTF-8 portable con ajustes y componentes H1. Una entrada JSON se reserializa conservando campos adicionales. |
| 3 `MIDI` | SMF 1, 96 PPQ, arreglo activo. No conserva sonido H1; posibles redondeos y reutilización de canales después de 15 pistas musicales. |

Integridad de imagen no acredita origen ni identidad de unidad. La aplicación
importa un archivo por vez (máximo 4 MiB), por lo que un BIN suelto no tiene
referencia externa; para conservar el par usar ZIP. Cada copia tiene directorio
privado propio y se conserva aunque falle la conversión. Se ignoran `.partial`.
La exportación pasa sólo el archivo elegido al selector tras escribirlo en
privado. No certifica recepción ni durabilidad en el proveedor.

## Sesión y ciclo de vida de `mobile/`

La aplicación mantiene `session-v1.json` en su raíz privada. Registra la
última toma validada (identificador relativo y SHA-256) y la etapa pendiente
antes de importar, validar o exportar JSON/MIDI. Escribe un temporal con
`flush` y lo renombra en el mismo directorio. Sólo confirma otra toma tras
comprobar la huella antes y después de abrirla con la ABI. La recuperación
busca el identificador entre las copias enumeradas sin seguir enlaces: el
contenido del registro no se usa como ruta. Un registro ilegible, una copia
ausente o una huella distinta requieren elegir la copia manualmente.

Al arrancar o regresar de `hidden`/`paused`/`detached` se reabre la última
toma íntegra por FFI. Al suspender, se retira la ficha, se solicita cancelar
la validación y se invalidan resultados anteriores, incluso si ya salieron
del hilo Rust. Si hay tarea, se espera su fin antes de recuperar. No se
interrumpe un selector nativo al perder foco: puede ser el propio diálogo
del sistema. Si queda una etapa sin confirmar tras reiniciar, aparece un
aviso; una exportación incierta exige revisar el destino. No se repiten
entregas ni importaciones automáticamente.

**Ayuda y avisos** funciona sin red: explica recuperación, primera copia
externa, límites al compartir, licencia MIT y créditos H1. El diagnóstico
se previsualiza antes de copiar y sólo usa versión, perfil, etapa, código
local y orientación; no adjunta nombres, rutas, contenido ni mensajes del SO.

Alcance: una instancia local. No hay arbitraje entre procesos, sincronización
del directorio frente a pérdida eléctrica, recuperación del diálogo externo,
limpieza tras caída ni migración de biblioteca. No se conserva el historial
de tareas, el filtro ni el desplazamiento al reiniciar.

## Reproducir en Linux

Requiere checkout H1 fijado por `build.rs`, Cargo, compilador C y Flutter
con escritorio Linux. Ejecutar desde la raíz y después desde `mobile/`:

```sh
cargo test --locked --test abi
cargo test --locked --features midir --test abi
cargo build --locked --release --lib
cc -Wall -Wextra -Werror -Iinclude tests/abi_client.c -Ltarget/release -lfm1_h1 \
  -Wl,-rpath,"$PWD/target/release" -o target/abi_client
target/abi_client /ruta/absoluta/captura.zip
cd mobile
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build linux --release
```

Recompilar Rust antes de cada paquete: CMake copia `target/release/libfm1_h1.so`
en `bundle/lib/`. Para el contraste opcional, `flutter test
--dart-define=FM1_REFERENCE=/directorio/absoluto` con `first.zip`, `cancion.json`
y `proyecto.mid` de la misma toma, privados y sólo leídos.

## Evidencia y límites · 2026-12-20

* Linux x64, Cargo 1.93.1, Flutter 3.50.3 / Dart 3.14.3. Pruebas Rust con y
  sin `midir`, cliente C (100 cancelaciones y cierres, lectura, capacidad
  insuficiente y cancelación tardía), análisis Flutter, seis pruebas Flutter
  y paquete release correctos. Biblioteca del paquete idéntica a la ensayada.
  100 ciclos Dart → ABI alternando BIN sintético y JSON, comparando ficha,
  proyecto y MIDI, más reapertura tras error. Widget 360×800: navegación,
  búsqueda y apertura real por FFI. Referencia local: ZIP y revisión producen
  ficha y MIDI idénticos, también frente al SMF de CLI. Modelo musical igual
  tras interpretar el campo opcional `bars` ausente en el proyecto antiguo
  desde H1SG. Se probó relectura del registro con temporales, corrupción
  y ausencia de archivo, suspensión simulada en Flutter con revalidación
  FFI, cambio de huella, resultado tardío descartado, aviso de entrega
  pendiente y copia del diagnóstico con portapapeles simulado. No se midieron
  fugas ni se probaron diálogos nativos reales ni terminación forzada por el SO.
* [Android x86_64 y ARM64](ANDROID.md): APK release separados, mínimo 24.
  En AVD x86_64 Android 15 se verificaron FFI, selectores, recuperación
  tras suspensión y cierre forzado, y exportaciones idénticas a Linux con
  datos sintéticos. ARM64 sólo compilado y empaquetado.
* iOS físico **pendiente**: requiere macOS/Xcode, firma y Rust
  `aarch64-apple-ios`. Plantilla iOS 15; `FM1.xcconfig` apunta a la biblioteca
  estática release y retiene símbolos para `DynamicLibrary.process()`.
  Enlace y distribución sin validar. Windows y macOS pendientes.
* Sin adaptadores SysEx, hardware, reproducción ni WAV en esta ABI. Los ciclos
  no ejercitan ni acreditan reinicio del motor C. Faltan accesibilidad real,
  suspensión/reanudación en dispositivos y prueba transversal 5 completa.
