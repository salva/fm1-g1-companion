# Transporte local Linux

Desde `desktop/lib/main.dart`, importar `transport.dart` y mantener un
`final transport = Transport();` por ventana. En el estudio:

* Al abrir o recuperar un documento, `transport.bind(s.path, s.info, reset: true)`.
  Antes de editar, deshacer o iniciar otra tarea, `transport.pause()`. Al
  finalizar con sesión válida, `transport.bind(s.path, s.info)`; la misma ruta
  conserva la escucha preparada. Cada revisión debe tener ruta propia.
* Insertar `TransportBar(transport, enabled: !busy)` con fondo oscuro y ancho
  acotado (`Expanded` si está en una fila). Dejar altura flexible para la
  segunda fila en ventanas estrechas y para los errores. Espacio fuera de
  controles llama a `transport.toggle()` **fuera** de `work`, para poder
  parar durante la preparación. `transport.stop()` al salir y
  `transport.dispose()` en `dispose`.
* El reloj abre la lista de partes. Para un control externo de «Escuchar
  desde aquí», usar `transport.seekPart(numeroDesdeUno); transport.play();`.
  `transport` es un `ChangeNotifier`: `part` cuenta desde 1 y `position`,
  `frames`, `seek` e `interval` usan cuadros estéreo a 44 100 Hz. La
  repetición `[inicio, fin)` sólo recorre el WAV temporal.
* En la comparación, pausar el estudio y esperar
  `final path = await compareProjects(context, rutaJsonA, rutaJsonB);`.
  Abrir sólo si `path != null`. Las fechas mostradas son de modificación
  local. La escucha usa la misma posición temporal, no el mismo compás.

`export` genera la mezcla en un directorio temporal privado. Detener anula
el autoarranque, aunque `run` puede terminar el render en segundo plano.
La salida valida la cabecera PCM de Hound y envía muestras empaquetadas de
24 bits a `aplay` (`alsa-utils`, `plug:default`). El reloj es una estimación
monotónica limitada por los cuadros entregados, sin compensación de latencia
del dispositivo. No se garantiza reproducción bit a bit después de ALSA.

Prueba: `cd desktop` y `flutter test --no-pub test/transport_test.dart`.
Usa WAV sintético y procesos locales, incluido `plug:null` si hay `aplay`.
No mide la salida física ni certifica paridad del motor con el FM‑1.
