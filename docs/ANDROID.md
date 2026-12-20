# Android · ensayo offline en Linux x86_64

## Estado · 2026-12-20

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
