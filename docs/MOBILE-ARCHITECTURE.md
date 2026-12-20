# Arquitectura móvil · de la toma a la entrega

## Decisión de integración R0 · prevalece sobre las alternativas de abajo

* Android: servicio privado `:render` de un solo uso, sin modificar H1 ni
  transformar LLVM. El proceso de la interfaz nunca renderiza. Render local
  a fichero privado por bloques, un identificador por petición, sin WAV por
  Binder. Tras resultado o cancelación descartar el proceso completo antes
  de otro render. En otros hosts la capacidad queda apagada hasta probar su
  aislamiento. La instrumentación de §1 queda como investigación alternativa.
* Mantener el registro de trabajos v1 y ampliarlo de forma aditiva con
  edición e inspección. No se requiere un segundo planificador general v2.
  `Song.info['song']` lleva `editor_info`; la falta de MIDI se indica aparte.
  Las propuestas de cambio usan la semántica Rust de §4. La app sólo pasa
  rutas privadas previamente enumeradas o creadas por ella, nunca URI.
* Catálogo e historial privados Dart con las garantías de §3 y la estructura
  `take-*` v1 existente, metadatos separados. No importar `clap` ni duplicar
  el contenido durante la migración. Integridad de imagen, conversión y
  edición musical pertenecen a Rust. La persistencia del historial es la
  autoridad del cursor por toma; `session-v1.json` recuerda la toma raíz.
* Android posee los selectores y la salida, con canales específicos acotados.
  El puente de captura de §6 puede usar FFI para el protocolo y un canal de
  plataforma para los bytes en lugar de JNI. Bloquear lectura pública hasta
  la prueba física; no bloquear enumeración local sin tráfico.

Propuesta para revisión, 20-12-2026. **Una toma conserva el original; una
revisión identifica lo que se edita, escucha y exporta.** Flutter coordina
la sesión; Rust valida y publica archivos privados; Kotlin posee los recursos
Android. El motor H1 se reinicia dentro del proceso antes de cada mezcla.
Escucha y entrega usan el mismo WAV terminado.

## Punto de partida y alcance

* [ABI v1](ABI.md) y [ensayo Android](ANDROID.md): funcionan apertura,
  ficha, JSON, MIDI y recuperación en AVD x86_64. ARM64 sólo empaquetado.
  `src/abi.rs` mantiene un trabajo hasta su cierre y genera los tres
  resultados juntos. No ejecuta H1. Los 100 ciclos existentes no demuestran
  reinicio del sintetizador.
* `mobile/lib/library.dart` enumera `take-*`, importa hasta 4 MiB y entrega
  bytes en memoria. `session.dart` recuerda una toma y una etapa, no ramas.
  En escritorio `desktop/lib/session.dart` invoca la CLI y `transport.dart`
  depende de ALSA. Reutilizar contratos de datos y casos de prueba; el
  teléfono no necesita ejecutables auxiliares.
* [UC40](USE-CASES.md) excluye edición avanzada. Primera entrega: abrir,
  copiar, escuchar y compartir. La edición solicitada es una ampliación:
  habilitar primero tempo y mezcla sobre copias, después LOOP, STEP y SONG
  al aprobar su alcance y controles accesibles. Ninguna fase escribe en el
  instrumento. iOS comparte núcleo y formatos; faltan adaptadores y pruebas
  en macOS, Xcode y dispositivo.

## 1. Reinicio H1 verificable

`src/music.rs::wav_until` consume `USED` antes de cargar, incluso si falla.
Quitar ese cerrojo o serializar llamadas no reinicia nada. `h1_init` en
`repos/h1/core/h1.c` llama a inicializadores parciales. Hay estado estático
en `synth.c` (voces, `blkno`, `lfo_rng`), `fx.c` (eco y reverberación) y
`native/render.c` (`gain_now` local estático). Poner a cero sólo los búferes
pierde inicializadores distintos de cero. Un isolate Dart comparte la misma
biblioteca; descargarla no garantiza una instancia limpia. Un servicio en
otro proceso sólo resolvería Android y no cumpliría [P1](PLAN.md).

**Decisión propuesta: generar una tabla de estado por unidad de compilación
y guardar su imagen inicial en RAM.** Hacer primero una prueba de viabilidad
Linux/NDK. No editar ni generar archivos bajo `repos/h1/core`.

1. Conservar en `build.rs` la revisión `144e131c909aeb47dbd3bfa72fbbc2de2a3383e9`,
   la lista de fuentes Git, C99, O2 y las restricciones de coma flotante.
   Para el perfil reiniciable, emitir bitcode con Clang para el destino,
   incluyendo `native/render.c`. Una herramienta de host basada en LLVM de
   versión compatible recorre las definiciones globales mutables del módulo
   antes de la optimización, incluidos estáticos locales y secciones propias.
   Emite en el mismo módulo una función de enumeración con nombre único que
   entrega dirección y tamaño según el `DataLayout` de destino. Generar en
   `OUT_DIR` el registro que referencia todas las funciones. Compilar esos
   módulos a objetos PIC sin LTO, con optimización una sola vez. No depender
   de nombres privados del enlazador ni copiar segmentos de toda la app.
2. Auditar el inventario por revisión y arquitectura: incluir datos con
   relocaciones ya resueltas y ceros; excluir constantes, declaraciones y
   metadatos LLVM. Resolver cada externo mutable en una única definición;
   rechazar TLS, constructores con recursos, alias sin resolver, memoria
   dinámica persistente o dependencias mutables externas no cubiertas.
   Verificar tamaños, duplicados y solapamientos. Un cambio de inventario
   exige revisión. El almacenamiento de la copia y el bloqueo viven en Rust,
   fuera de las unidades instrumentadas.
3. `Engine.render(song, sink, cancel, progress)` adquiere exclusividad de
   proceso antes de **cualquier** entrada C. Una vez, antes del primer
   `companion_start`, copia todas las regiones ya reubicadas. Antes de cada
   carga restaura sus bytes en las mismas direcciones, también tras error o
   cancelación. La copia nunca sale del proceso. Mantener el bloqueo hasta
   terminar la última llamada C; otro render recibe `BUSY`. Encapsular los
   símbolos C para impedir accesos que eludan el bloqueo. Si falla la captura,
   deshabilitar audio. Mantener `USED` en compilaciones sin reinicio.
4. Conservar la ruta de `wav_until`: `state` y `combined`, MASTER 1000,
   límite y suavizado de ganancia, bloques de hasta 256 cuadros, reloj
   `h1_frame` a 60 Hz calculado desde cuadros, una vuelta de `Song::frames()`.
   Cancelar entre bloques. Finalizar Hound, vaciar el escritor y comprobar
   errores de cierre antes de publicar PCM estéreo 44 100 Hz/24 bits en WAV.

Coste: una segunda copia del estado mutable, restauración lineal y herramienta
LLVM adicional. Medir bytes, pico de memoria, tiempo al primer sonido y
duración del render. El NDK no garantiza las herramientas de desarrollo de
LLVM compatibles; fijar y probar el par compilador/herramienta en CI antes
de activar la capacidad. Si falla, conservar las funciones offline y estudiar
una instancia WebAssembly nueva por mezcla (coste de ejecución y paridad
por demostrar). No prometer que el bitcode de Apple sea intercambiable.

**Criterio de aceptación:** referencia C sin instrumentación arrancada limpia
por canción en el mismo destino. Comparar número de cuadros y PCM antes y
después de MASTER, muestra a muestra, con A→B→A, A→A, FX largos, distintas
ganancias, STEP/SONG, carga rechazada tras inicializar, cancelación intermedia
y fallo de escritura. Repetir 100 ciclos y provocar dos peticiones simultáneas.
Registrar revisión, flags, ABI, primer desvío y memoria. Comparar plataformas
por separado según [fidelidad](FIDELITY.md); esto no acredita salida física.

## 2. Contrato FFI propuesto

Conservar `fm1_abi_version() == 1` y los símbolos de `include/fm1.h` para
clientes actuales. Añadir una extensión con prefijo `fm1_v2_` y negociación
propia `capabilities()` (máscara de operaciones disponibles, 64 bits).
Si falta el símbolo, usar v1. Un único registro de trabajos para ambos
prefijos; una operación abierta por biblioteca, incluso tras el terminal.

| Operación v2 | Entrada y resultado |
|---|---|
| `start(root, rootLen, request, requestLen)` | Raíz privada absoluta UTF-8 y petición JSON UTF-8 copiada al entrar, máximo 256 KiB. Devuelve ID positivo de 64 bits o error negativo. |
| `poll(id)` / `cancel(id)` | Estados v1. Cancelación cooperativa hasta reservar la publicación bajo el mismo bloqueo que consulta `cancel`; después prevalece el resultado real. |
| `read(id, kind, out, capacity)` | Patrón v1 de dos llamadas, memoria del llamador. `RESULT` terminal JSON, `ERROR` con código y etapa, `PROGRESS` instantánea de tamaño fijo con etapa y contadores de 64 bits durante ejecución. |
| `close(id)` | Cancela si procede, espera al trabajador y libera el ID. Siempre en `finally`, fuera del hilo UI. No borra resultados publicados. |

Petición: versión, operación, `requestId` único persistido, identificadores
de entrada, SHA-256 esperado y parámetros tipados. Rechazar campos desconocidos,
NUL, enlaces, rutas externas y tamaños fuera de contrato. Resolver IDs por
enumeración dentro de la raíz. Respuesta: versión, petición, revisión,
diagnósticos y, para archivos, `artifactId`, formato, bytes y SHA-256.
Nunca pasar URI de proveedor a Rust ni WAV por `Uint8List`. Paginar listados;
si un resultado supera el límite acordado de 4 MiB devolver referencia privada.
Conservar errores v1 y distinguir conflicto de revisión, falta de espacio,
capacidad ausente y desconexión mediante códigos v2 estables.

`NativeJobs` vive en un isolate persistente. Recibe solicitudes, sondea
progreso, permite cancelar mientras trabaja Rust y devuelve datos sin
punteros. Cada evento lleva `requestId`, generación de sesión y revisión.
Un resultado tardío no cambia la pantalla; una publicación ya realizada
se reconcilia por ID. Nunca esperar un hilo con el bloqueo que éste necesita.

## 3. Toma, catálogo e historial

Separar tres operaciones duraderas: archivar, convertir y editar. Una imagen
válida sin canción interpretable sigue siendo una copia útil.

* **`Catalog.preview/import/list/check/label/compare`**. Extraer de
  `src/catalog.rs` la lógica independiente de `clap` a la biblioteca;
  hoy `src/lib.rs` no exporta ese módulo. Adoptar la estructura privada
  [`.fm1/takes` y `.fm1/objects`](CATALOG.md). Registrar una ocasión por
  petición, aunque se repita la imagen. Reintentar la misma clave y huella
  devuelve la misma ocasión; distinta huella da conflicto. Incluir el JSON
  asociado en la huella de entrada. Comparar imágenes por sus bytes, no ZIP.
  Etiquetas con versión esperada. Listado reconstruible con error por fila,
  fecha desconocida explícita, integridad local, referencia externa y estado
  musical separados. No deducir autenticidad de una suma.
* **Migración**. Enumerar `take-*` como hace `Library.entries`, ignorar
  parciales y enlaces, comprobar huella y registrar correspondencia estable
  de ID antiguo a nuevo. Procesar por fila con clave repetible; conservar
  originales y entradas no interpretables. Traducir `session-v1.json` sólo
  tras verificar la toma. Una interrupción permite continuar sin duplicar.
* **`Document.open(takeId)`**. Para BIN/ZIP usar `Image::open` y
  `project::convert`; para JSON, `RenderInput::read`. Validar con `build`
  y crear revisión raíz `song/1`. `inspect(revisionId)` devuelve
  `editor_info()` con paleta, notas, opciones STEP, FX y entrega. Hoy
  `editor_info` llama a `music::delivery`, que codifica MIDI: separar los
  errores de entrega para que un fallo MIDI no impida abrir ni guardar.
* **`History.commit(baseId, baseHash, expectedGeneration, action)`**.
  Guardar bajo `sessions/<id>/` nodos inmutables con proyecto, ID, padre,
  acción, fecha, huella y petición. Un manifiesto versionado apunta al nodo
  activo y al árbol confirmado. `checkout`, `undo` y `redo(childId)` cambian
  el cursor y su generación; editar desde un padre conserva las demás ramas.
  Nombres y favoritos son referencias. El historial procede de acciones
  locales, nunca de restos del anillo de flash.

Un escritor por raíz, bloqueo del sistema sobre archivo privado y comprobación
de generación dentro del bloqueo. Escribir temporal en el mismo volumen,
sincronizar, reabrir y validar, renombrar nodo y por último sustituir el
manifiesto; sincronizar directorio donde se admita. El cambio de manifiesto
confirma la revisión. Conservar generación previa íntegra. Al recuperar,
validar hashes, padres y ausencia de ciclos; ofrecer nodos huérfanos válidos
por separado. No elegir por fecha. Disco lleno o conflicto conserva el
cursor anterior. La sesión de UI sólo referencia este estado.

## 4. Edición y transporte

`Editor.apply` acepta una de estas acciones por confirmación. Rust transforma
la revisión base, vuelve a ejecutar `RenderInput::build` y entrega el nuevo
documento al historial. Dart conserva sólo el borrador y la selección.

| Acción | Implementación en `src/project.rs` |
|---|---|
| `batch` | `revise`, 1–256 `Change` ordenados: notas LOOP, mezcla, FX y arreglo SONG. Capas y secciones desde 1; usar las referencias de evento devueltas por `loop_notes` para esa revisión. |
| `sequence` | `sequence(SequenceEdit)`: modo, tempo, swing, compases y rejilla según opciones válidas. |
| `step` | `step(StepEdit)`: paso desde 1, posición 1–8, nota ausente borra; la conversión a índices internos corresponde a Rust. |
| `layer` | `edit`: transposición y ajuste de mando según validación del núcleo. |

Un gesto continuo genera una revisión al confirmar. No encadenar varias
publicaciones para simular una transacción. Antes de cambiar de documento
ofrecer aplicar, descartar o quedarse. Al editar o mover el cursor, pausar,
invalidar la preparación anterior y volver a consultar la ficha. Ofrecer
entrada numérica y navegación por lista además del arrastre.

`Transport.prepare(revisionId, hash)` solicita `render` o reutiliza un WAV
verificado por hash de proyecto, revisión H1, versión del renderizador,
arquitectura y parámetros. `play`, `pause`, `stop`, `seek(frame)` y
`loop(start,end)` operan sobre cuadros estéreo y rango semiabierto.
`stop` invalida el autoarranque aunque la mezcla termine después. Caché
privada con cuota y referencias activas; nunca desalojar durante reproducción
o entrega. Preparar toda la vuelta simplifica saltos y comparación, a costa
de latencia y unos 15,9 MB por minuto.

Android: `AudioTrack` en modo flujo, hilo dedicado y búferes acotados.
Leer los chunks RIFF, comprobar formato y longitud, convertir PCM24 con
signo a flotante para escucha, manejar escrituras parciales y medir posición
por cuadros reproducidos. Al saltar, pausar, vaciar y restablecer el origen
del contador. El mezclador del sistema puede remuestrear. iOS: mismo puerto
con `AVAudioEngine` y gestión de `AVAudioSession`, pendiente.

## 5. Exportación y entrega externa

`Delivery.plan(revisionId, format)` consulta `music::delivery`: duración,
motor, tamaño PCM, soporte WAV y pérdidas MIDI. `prepare` fija la revisión:
JSON editable con componentes H1, SMF 1 a 96 PPQ con `music::midi(song,true)`
o el WAV de escucha. Advertir redondeos, colisiones, ausencia de timbres/FX
y reutilización de canales tras 15 pistas musicales. Verificar espacio para
temporales y salida; rechazar WAV si `frames × 6 + 128` alcanza el límite
de `u32`. Reabrir y comprobar la salida privada antes de ofrecerla.

`Destination.save(artifactId)` usa en Android `ACTION_CREATE_DOCUMENT` y
copia por bloques con `ContentResolver`; `share` concede lectura temporal
de un único archivo mediante `FileProvider`. Mantener la copia compartida
mientras el receptor pueda necesitarla. No adjuntar biblioteca ni ZIP al
compartir música. La copia de seguridad ZIP tiene acción propia. El proveedor
puede dejar un destino parcial: distinguir preparado, selector cancelado,
copia terminada y destino incierto. No prometer atomicidad externa ni
recepción; no reintentar sin intervención. El límite de importación actual
no se aplica al WAV generado.

## 6. Android USB-MIDI de sólo lectura

**Sólo lectura de flash requiere tráfico bidireccional.** `MidiManager`
enumera sin transmitir dispositivos USB MIDI 1.0 de flujo de bytes; desde
API 33 seleccionar explícitamente ese transporte. MIDI y USB host opcionales
para poder instalar sin ellos. Mostrar pares con ID de dispositivo y números
de puerto; exigir elección inequívoca. `MidiInputPort` recibe nuestras
solicitudes hacia el aparato y `MidiOutputPort` entrega respuestas a un
`MidiReceiver`. No mezclar con acceso USB crudo. Tratar apertura nula,
permiso denegado, puerto ocupado y retirada como estados recuperables.

* `UsbMidi.list/open(pair)/close` en Kotlin posee dispositivo, puertos,
  receptor, callback de retirada y generación. Un ejecutor serie y una sola
  sesión local. Los nombres no identifican una unidad y el bloqueo local
  no excluye otras aplicaciones.
* Separar `src/g1.rs` en protocolo puro disponible sin `midir` y adaptador
  de escritorio. Hoy el módulo completo está condicionado por esa feature.
  Compartir identidad, `request`, `response` y secuencia de `read_session`.
  `Capture.identify` y `Capture.copy` son las únicas órdenes públicas.
  El trabajador Rust entrega a Kotlin por JNI `nextTx(job,buffer,timeout)`
  y recibe `feedRx(job,bytes)` o `disconnect(job)` mediante colas acotadas.
  JNI enlaza la misma instancia de biblioteca que FFI. Dart sólo ve etapas,
  progreso y resultado. No hay envío arbitrario desde UI.
* Reensamblar SysEx entre callbacks respetando desplazamiento y longitud,
  múltiples tramas por bloque, tiempo real intercalado y límites (320 bytes
  de acumulación, respuesta G1 hasta 312). Descartar tramas inválidas,
  reiniciar al nuevo inicio, abortar ante desbordamiento de cola. Correlacionar
  por generación, operación, token, página y CRC. Una petición en vuelo.
* Permitir exclusivamente consultas de identidad corta/completa y operaciones
  G1 `I`, `B`, `R`, `E`, `A`. Una identidad corta no acredita versión.
  Mostrar perfil y mapa; exigir G1 con `READ`, protocolo 1, 1 MiB y páginas
  de 256 bytes. H1 sin esa capacidad sólo se identifica. Si está ocupado,
  esperar al autoguardado sin forzarlo. Se copia flash persistida, no RAM.
* Abrir sesión con token nuevo, leer 4096 páginas en orden y validar longitud
  y CRC32 finales. Como en `g1.rs`, plazo monotónico de 1 s por intento,
  hasta tres intentos de `I/B/R`, `E` una sola vez. Ante fallo o cancelación
  intentar `A` una vez si sigue conectado; sin confirmación esperar caducidad
  (5,1 s) antes de otra sesión. No publicar si se pierde la respuesta final.
  Cerrar puertos y descartar parciales; otro intento empieza desde cero.
* Generar ZIP privado con metadatos, reabrir con `Image::open` y comprobar
  huella antes de publicar la toma. Convertir después en otro trabajo.
  Si se cancela la conversión, el ZIP sigue disponible sin nueva descarga.

## 7. Ciclo de vida y recuperación

`SessionCoordinator` es el único dueño del trabajo, generación y selección.
Persistir `session-v2.json` por sustitución antes de cada efecto externo:
etapa, petición, toma, sesión, revisión, huellas y artefacto si existe.
Nunca construir rutas desde el registro. Distinguir preparación privada,
selector abierto y escritura externa.

| Evento | Conducta |
|---|---|
| `inactive`, llamada, pérdida de foco de audio o cambio de salida | Pausar y retirar autoarranque. No considerar el selector del sistema una cancelación. |
| `hidden`, `paused`, `detached` o cierre | Invalidar generación, detener audio y liberar foco. Cancelar trabajos privados pendientes y solicitar aborto USB también desde el ciclo nativo. Esperar cierre fuera de UI. El SO puede matar sin callback. |
| Selector devuelve antes de `resumed` | Retener resultado para la petición vigente; diferir validación hasta `resumed`. No abrir otro selector. |
| Vuelta o arranque frío | Esperar el cierre anterior si existe. Reconciliar publicaciones por petición, limpiar sólo temporales propios sin dueño activo y revalidar toma y revisión por huella y FFI. Mostrar recuperación o elección manual si hay daños. |
| Caída durante USB o entrega | Respetar caducidad si la liberación es incierta. Mostrar ZIP ya confirmado o destino incierto. Nunca reanudar transmisión, escucha ni entrega automáticamente. |

En Android solicitar foco sólo al reproducir en primer plano, adaptar la API
al mínimo 24 y escuchar desconexión de auriculares. El cierre nativo debe ser
idempotente aunque Flutter ya haya desaparecido. Diagnóstico local revisable
con versión, etapa y código; excluir nombres, rutas y contenido musical.

## 8. División para implementación paralela

Congelar primero los nombres de operaciones, estados, unidades y ejemplos
de respuesta con una toma sintética. Cada fila puede trabajar con un doble
del puerto vecino. Un único integrador modifica `src/lib.rs`, la cabecera,
el registro FFI y el arranque Flutter.

| Frente y archivos propuestos | Entrega independiente y prueba de integración |
|---|---|
| Motor · `native/reset/`, `build.rs`, `src/engine.rs`, `src/music.rs` | Inventario y `Engine.render`; superar la prueba de reinicio antes de anunciar audio. |
| ABI · `include/fm1.h`, `src/abi/`, `mobile/lib/native/` | Registro compartido y `NativeJobs`; cliente C y Dart con v1/v2, ID obsoleto, cancelación frente a publicación y cierre. |
| Documentos · `src/document.rs`, `mobile/lib/editor/` | `inspect/apply`; contrastar JSON y ficha con CLI, lotes inválidos sin cambio y STEP en límites. |
| Persistencia · `src/store/`, `mobile/lib/library/` | Catálogo, migración e historial; duplicados, ramas, corrupción y caída antes/después de cada renombrado. |
| Escucha y entrega · `mobile/lib/transport/`, `mobile/lib/delivery/`, Kotlin `AudioSink` y `Destination` | WAV sintético y selector simulado; comprobar saltos, pérdida de foco, espacio insuficiente, cancelación y equivalencia del archivo preparado. |
| Captura · `src/g1/`, Kotlin `UsbMidi`, puente JNI | Transporte falso con fragmentación, CRC, desconexión, respuesta tardía y pérdida de `E`; verificar lista cerrada de solicitudes. |
| Sesión · `mobile/lib/session/`, `mobile/lib/main.dart` | Coordinar dobles y después flujos reales; rotación, texto grande, lector de pantalla, suspensión y cierre forzado en cada etapa. |

Orden de integración: ABI y recuperación con importación actual → catálogo
y revisiones → escucha y entrega tras validar motor → captura física. La
edición se conecta sobre revisiones sin depender de USB. Repetir en Linux y
AVD las pruebas de regresión de [Android](ANDROID.md); reservar para ARM64
físico y Android mínimo las pruebas de recursos, foco y USB con FM-1,
incluidas dos lecturas independientes en reposo comparadas por imagen.
Registrar por plataforma qué se compiló, qué se ejecutó y qué queda pendiente.
