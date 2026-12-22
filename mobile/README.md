# G1 Companion · estudio offline

Biblioteca admite proyectos JSON G1W1 y copias ZIP verificadas de G1 USB-MIDI
(mapas 2, 3 y 4; máximo 4 MiB). La comprobación de integridad de la copia
es independiente de la lectura de la canción vigente. En Escucha elige una parte y una capa.
Editar → Arreglo, Patrón o Mezcla permite modificar la canción sin cambiar
el original. Historial permite volver atrás y conservar varias ramas.
En Android, escucha y exportación WAV usan el mismo render G1 privado.
Exportar permite guardar o compartir un único archivo musical. Las copias
de memoria tienen una salida privada en Biblioteca.

El núcleo `g1_core` conserva la ABI C `fm1_v1_*`. Compilar primero `cargo build --locked --release`
en la raíz y después `flutter pub get` y `flutter run -d linux` aquí.
Linux permite ensayar la interfaz de teléfono sin conectar el instrumento.
Android: `bash build-android.sh x86_64` o `bash build-android.sh arm64-v8a`.
La enumeración USB-MIDI no transmite. La captura G1 de sólo lectura
requiere una compilación de laboratorio con `FM1_G1_LAB=true bash build-android.sh arm64-v8a`.
El identificador Android es `com.example.g1_companion`; la clase de inicio
sigue siendo `com.example.fm1_mobile.MainActivity` y la variante de estrés añade `.stress` al identificador.
`flutter test` usa una captura sintética sin conectar ningún dispositivo.
