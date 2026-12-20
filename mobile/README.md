# FM-1 móvil · prototipo offline

Biblioteca privada, consulta de la canción y salida JSON/MIDI mediante
[ABI C v1](../docs/ABI.md). Compilar primero `cargo build --locked --release --lib`
en la raíz y después `flutter pub get` y `flutter run -d linux` aquí.
Linux permite ensayar la interfaz de teléfono sin conectar el instrumento.
[Android: compilación y ensayo AVD](../docs/ANDROID.md). Probado en Android
15 x86_64; ARM64 sólo empaquetado. iOS y pruebas físicas pendientes.
Sin audio ni USB.
