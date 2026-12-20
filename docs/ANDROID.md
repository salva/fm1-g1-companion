# Android · ensayo offline en Linux x86_64

## Estudio R1–R5 · 2026-12-20

Android 15 API 35 x86_64, APK release actualizado con `install -r` sin
borrar tomas. [Bruma](../tools/mobile_demo.py) es sintética. Capturas del
[transporte](android-capturas/audio.png), [patrón y salida](android-capturas/patterns.png)
y [mezcla con historial](android-capturas/mezcla.png). No se distribuye
la referencia privada. ARM64: compilación y empaquetado, sin ejecución.

Código de aplicación `da9b4f4`: análisis Dart limpio, 71 pruebas móviles
con Bruma y referencia local. Rust: 28 sin MIDI y 33 con `midir`.
En el AVD, [texto al 200 % y horizontal](android-capturas/acceso.jpg):
el transporte completo pasa al contenido desplazable y las partes pueden
leerse como lista. Se restauró la escala 1.0 y la orientación vertical.

| Casos | Evidencia y límites |
|---|---|
| M01–05 | AVD: importación, actualización y reapertura. Flutter/FFI: par BIN + JSON, migración, huellas y colecciones. Sin traslado entre teléfonos físicos. |
| M06–09 | AVD sin FM‑1. Pruebas de protocolo, tramas y cancelación. [G1](MOBILE-G1.md) restringido a laboratorio: faltan permisos, desconexiones y autoguardado reales. |
| M10 | Pruebas de separación BIN/ZIP frente a entrega musical. Pendiente comprobar segundo soporte físico. |
| M11–14 | AVD: selección de capa, parte y reproducción H1. Flutter y JVM: transporte, interrupción y diagnóstico. Sin certificación acústica, llamada, auriculares o Bluetooth. |
| M15–20 | Widgets y FFI: tempo, swing, LOOP, transposición, STEP y compás 7/8. AVD: navegación entre patrones. |
| M21–24 | AVD: duplicar y excluir. FFI: hasta 16 partes, Solo, volumen, reasignación, K1–4, ADSR, LFO y FX. |
| M25–26 | AVD: r2 y r3 desde r1, cierre forzado, recuperación de ambas y vuelta al original. Widgets: borradores numéricos, teclado y descarte. |
| M27–30 | AVD: SAF local, relectura y comparación con Linux. Pruebas de bloqueo JSON y entrega incierta. Pendientes proveedores remotos. |
| M31–32 | Pruebas de recuperación, filtrado y entrega individual. Pendiente receptor externo instrumentado y caducidad en teléfono. |
| M33–35 | Widgets de estudio a 320×640 al 200 %, 360×720 y 640×320 con teclado. Pendientes tableta, multiventana, lector, teclado físico, contraste y movimiento reducido reales. |

Bruma r1, 96 BPM, 40 s, 216 ataques MIDI. SHA-256 de los ficheros completos
en Descargas, idénticos al resultado de `fm1-h1 export` en Linux x86_64:

* WAV, 10 584 068 bytes: `e0acce93bb9f4f6f64a1bf9dc8e3746af373913f3e185a57e09fb768a403852a`.
* MIDI, 1 818 bytes: `980e42c9c4200651dabc4a9e43a8573b02079b2c13d509a80060a9403b760e77`.

DocumentsUI añadía `.rtx` al indicar `audio/midi` para crear el documento.
Se comprobó `Bruma-r1.mid` con nombre libre tras cambiar el tipo de creación.
Si el nombre ya existe, el proveedor puede añadir `(1)` después de `.mid`:
usar un nombre nuevo. Compartir mantiene `audio/midi`.

El banco `mobile/test_driver/render_stress.dart` (`dfe5339`) pasó 100 ciclos
A→B→A, 300 renders sin caché, 10 cancelaciones y 10 proyectos inválidos.
Compara SHA-256 de PCM no silencioso. Para repetir, tras compilar x86_64,
desde `mobile/` y con el paquete de ensayo ausente, usar:

```sh
ORG_GRADLE_PROJECT_fm1Stress=true flutter build apk --release --target-platform android-x64 --split-per-abi -t test_driver/render_stress.dart
adb -s emulator-5556 install build/app/outputs/flutter-apk/app-x86_64-release.apk
adb -s emulator-5556 shell am start -W -n com.example.fm1_mobile.stress/com.example.fm1_mobile.MainActivity
adb -s emulator-5556 logcat -m 1 -e 'FM1_STRESS (PASS|FAIL)' -T 1
```

El banco tiene otro ID y directorio. **Recompilar la aplicación normal**
con `bash mobile/build-android.sh x86_64` desde la raíz antes de distribuir:
Flutter reutiliza el nombre del archivo APK.

## Ensayo inicial del prototipo · 2026-12-20

SDK de usuario con cmdline-tools de Google (13114758), platform-tools
37.0.3, emulador 37.3.10, JDK 21, Flutter 3.50.3 y Rust 1.93.1. Sólo
se aceptó `android-sdk-license`. `flutter doctor` puede avisar de otras
licencias o del adb del sistema; usar el adb del SDK. Análisis y seis
pruebas Linux correctas, incluida la generación de los datos sintéticos.
Compilación Rust/H1 para x86_64 y ARM64 con NDK 28.2.13676358. AVD Pixel 6
Android 15 x86_64 (API 35), KVM 12 activo con cuatro vCPU sin sudo.

APK release x86_64 instalado en el AVD. Se verificaron con adb y UI Automator:

* Importación desde DocumentsUI, búsqueda, navegación y ficha de `prueba.bin`
  por FFI: LOOP, 120 BPM, 4/4, 0.50 s, un ataque, dos pistas. Se corrigió
  la falsa interrupción cuando el selector entrega el resultado antes de
  `resumed`; la validación espera a que vuelva la actividad.
* Recuperación de la misma toma tras Inicio y tras `am force-stop`.
* Exportaciones a Descargas idénticas byte a byte a Linux (`cmp`): MIDI
  de 71 bytes y JSON de 59517 bytes. Reimportación como «Proyecto H1 validado».
* `force-stop` con el selector de salida MIDI abierto: al volver, aviso
  de destino incierto, sin nueva entrega, y recuperación del proyecto.

`aapt` confirmó mínimo 24 y destino 36 en ambos APK. ARM64 sólo compilado
y empaquetado. Sin prueba física, del mínimo Android 7 ni de proveedores remotos.

## Preparación

Usar el checkout H1 indicado en el README. Con Flutter, JDK 21 con `javac`, rustup,
unzip y [cmdline-tools](https://developer.android.com/studio#command-line-tools-only)
en PATH, definir `ANDROID_HOME` apuntando al SDK de usuario. Leer y decidir
sobre la licencia interactiva al instalar los paquetes:

```bash
sdkmanager --install platform-tools emulator 'platforms;android-36' \
  'platforms;android-35' 'cmake;3.22.1' \
  'build-tools;36.0.0' 'ndk;28.2.13676358' 'system-images;android-35;default;x86_64'
rustup target add x86_64-linux-android aarch64-linux-android
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
export ANDROID_AVD_HOME="$HOME/.config/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
emulator -accel-check
avdmanager create avd -n FM1_API35 -k 'system-images;android-35;default;x86_64' -d pixel_6
```

## Relanzar y compilar

En una terminal, con el puerto 5556 libre:

```bash
emulator -avd FM1_API35 -port 5556 -accel on -gpu swiftshader -feature -Vulkan -no-snapshot
```

Se ensayó sin interfaz de escritorio añadiendo `-no-window -no-audio`.
Con `-gpu software` el emulador terminó con SIGILL al abrir la aplicación.
Con SwiftShader sin Vulkan funcionó Impeller OpenGLES. Si aparece el aviso
de System UI durante el arranque en frío, se resolvió eligiendo «Wait».
Mantener `ANDROID_AVD_HOME` igual al crear y al arrancar: las dos
herramientas pueden elegir directorios predeterminados distintos.

En otra, con el mismo entorno, desde la raíz:

```bash
bash mobile/build-android.sh x86_64
adb -s emulator-5556 shell getprop sys.boot_completed  # esperar 1
adb -s emulator-5556 install -r mobile/build/app/outputs/flutter-apk/app-x86_64-release.apk
adb -s emulator-5556 shell am start -n com.example.fm1_mobile/.MainActivity
```

El script usa Clang del NDK para H1 y el enlace Rust (API 24, mínimo
de esta versión de Flutter), copia la biblioteca a `jniLibs` y comprueba
las cuatro bibliotecas del APK (Flutter, app, JNI y FFI). `--split-per-abi`
evita anunciar arquitecturas con sólo JNI. Para ARM64 pasar `arm64-v8a` en
vez de `x86_64`; genera `app-arm64-v8a-release.apk`. Firma de depuración, sólo
para pruebas. `Abi` abre `libfm1_h1.so` por nombre y exige versión 1.

## Reproducir la prueba

Generar un BIN sintético y referencias Linux en un directorio nuevo.
Usar un AVD con los tres nombres de prueba libres en Descargas:

```bash
cargo build --locked --release --lib
out=$(mktemp -d)
(cd mobile && flutter test --dart-define=FM1_SYNTHETIC="$out/ref")
adb -s emulator-5556 push "$out/ref/prueba.bin" /sdcard/Download/
adb -s emulator-5556 shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
  -d file:///sdcard/Download/prueba.bin
```

1. Biblioteca → Importar → Descargas → `prueba.bin`. Comprobar «Imagen
   sin referencia», 120 BPM, 0.50 s y un ataque. Probar búsqueda y volver
   a Escucha tras pasar por Inicio de Android.
2. Ejecutar `adb -s emulator-5556 shell am force-stop com.example.fm1_mobile`
   y repetir `am start`. Comprobar «Última copia reabierta y validada».
3. Exportar MIDI y JSON a Descargas sin sobrescribir archivos previos.
   Comparar con las referencias y reimportar el JSON como proyecto:

```bash
for f in cancion.mid proyecto.json; do
  adb -s emulator-5556 pull "/sdcard/Download/$f" "$out/$f" && cmp "$out/ref/$f" "$out/$f"
done
adb -s emulator-5556 emu kill
```
