# Android · ensayo offline en Linux x86_64

## Estado · 2026-12-20

Se abrió `/dev/kvm` sin sudo (`KVM_GET_API_VERSION` = 12). El SDK del
sistema sólo tenía platform-tools. Se prepararon cmdline-tools de Google
(13114758), JDK 21 y Rust 1.93.1 con ambos destinos Android en un entorno
de usuario. Flutter 3.50.3: análisis y cinco pruebas Linux correctas,
incluida la generación de los datos sintéticos. `sdkmanager` omitió los
seis paquetes a falta de aceptar `android-sdk-license`. **Pendiente**:
compilación cruzada, APK, aceleración del emulador y todo el ensayo en AVD.

## Preparación

Usar el checkout H1 indicado en el README. Con Flutter, Java 21, rustup,
unzip y [cmdline-tools](https://developer.android.com/studio#command-line-tools-only)
en PATH, definir `ANDROID_HOME` apuntando al SDK de usuario. Leer y decidir
sobre la licencia interactiva al instalar los paquetes:

```bash
sdkmanager --install platform-tools emulator 'platforms;android-36' \
  'build-tools;36.0.0' 'ndk;28.2.13676358' 'system-images;android-35;default;x86_64'
rustup target add x86_64-linux-android aarch64-linux-android
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
emulator -accel-check
avdmanager create avd -n FM1_API35 -k 'system-images;android-35;default;x86_64' -d pixel_6
```

## Relanzar y compilar

En una terminal, con el puerto 5556 libre:

```bash
emulator -avd FM1_API35 -port 5556 -accel on -gpu software -no-snapshot
```

En otra, con el mismo entorno, desde la raíz:

```bash
bash mobile/build-android.sh x86_64
adb -s emulator-5556 shell getprop sys.boot_completed  # esperar 1
adb -s emulator-5556 install -r mobile/build/app/outputs/flutter-apk/app-release.apk
adb -s emulator-5556 shell am start -n com.example.fm1_mobile/.MainActivity
```

El script usa Clang del NDK para H1 y el enlace Rust (API 24, mínimo
de esta versión de Flutter), copia la biblioteca a `jniLibs` y comprueba
las tres bibliotecas en el APK. Para ARM64 pasar `arm64-v8a` en vez de
`x86_64`; se reutiliza el nombre de salida. Firma de depuración, sólo
para pruebas. `Abi` abre `libfm1_h1.so` por nombre y exige versión 1.

## Prueba propuesta

Generar un BIN sintético y referencias Linux en un directorio nuevo:

```bash
cargo build --locked --release --lib
out=$(mktemp -d)
(cd mobile && flutter test --dart-define=FM1_SYNTHETIC="$out/ref")
adb -s emulator-5556 push "$out/ref/prueba.bin" /sdcard/Download/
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
