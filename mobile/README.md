# FM-1 móvil · estudio offline

Importa una toma en Biblioteca. En Escucha elige una parte y una capa.
Editar → Arreglo, Patrón o Mezcla permite modificar la canción sin cambiar
el original. Historial permite volver atrás y conservar varias ramas.
En Android, escucha y exportación WAV usan el mismo render H1 privado.
Exportar permite guardar o compartir un único archivo musical. Las copias
de memoria tienen una salida privada en Biblioteca.

![Escucha y exportación](../docs/android-capturas/audio.png)

[ABI C v1](../docs/ABI.md). Compilar primero `cargo build --locked --release --lib`
en la raíz y después `flutter pub get` y `flutter run -d linux` aquí.
Linux permite ensayar la interfaz de teléfono sin conectar el instrumento.
[Android: compilación y ensayo AVD](../docs/ANDROID.md). Probado en Android
15 x86_64; ARM64 sólo empaquetado. iOS y pruebas físicas pendientes.
La enumeración USB-MIDI no transmite. La [captura G1](../docs/MOBILE-G1.md)
es de laboratorio hasta verificar en placa las interrupciones y el autoguardado.
