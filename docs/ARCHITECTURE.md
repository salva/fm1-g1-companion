# Arquitectura del FM‑1 H1 Companion

Diseño objetivo para los [requisitos](SPEC.md). El [README](../README.md)
describe la CLI Python de captura y la CLI Rust de importación, extracción
y audio. G1 implementa lectura por MIDI. Existe [Flutter Linux](../desktop/README.md)
con procesos locales y un [prototipo móvil FFI](ABI.md) probado en Linux. Los
[casos de uso](USE-CASES.md) definen el comportamiento y el [estudio](UI.md)
su presentación. El orden de entregas está en [PLAN](PLAN.md).

## Flujo prioritario

`G1 → captura privada verificada → lector H1 → proyecto → escucha / SMF / WAV`.
En mapa 1 la zona de datos `0x97000..0xE0000` no incluye el estado
`0xFC000..0xFE000` (fines excluidos). G1 v1 entrega el MiB completo;
una futura lectura selectiva debe cubrir ambas ventanas en una sesión.
La calibración nunca es parte del proyecto. Conservar la captura aunque
falle la interpretación. Véase la [revisión adversarial](ADVERSARIAL-REVIEW.md).

El proyecto es JSON UTF‑8 versionado, no un estándar musical universal.
El intercambio con otras aplicaciones usa Standard MIDI File tipo 1. Los
eventos, pistas, pasos y partes son colecciones, no direcciones de flash.
El adaptador H1 conserva sus componentes musicales originales para reproducir
parámetros específicos y valida qué puede representar. Una revisión local
puede exceder las capacidades del aparato; bloquear esa salida sin recortar.
Las vistas derivadas (SMF, WAV) nunca son la fuente de verdad.

## Decisión de lenguaje

**Núcleo y CLI en Rust; dos GUI independientes en Flutter/Dart; motor
original de H1 en C99.** Véanse [justificación, variantes y alternativas](IMPLEMENTATION-DECISIONS.md).
Las aplicaciones funcionan sin red ni servidor local.

## Límites y dependencias

```text
CLI Rust       Flutter Linux → CLI local     Flutter móvil → ABI C
    │                       ↓                     ↓
    └───────────────────────┴─────────────────────┘
        ↓
casos de uso: capturar, verificar, inspeccionar, extraer, exportar, restaurar
        ↓
dominio: protocolo, imágenes, formatos H1, canción, plan de escritura
        ↑
adaptadores: MIDI, archivos, catálogo, motor C, salida de audio
```

Separación lógica inicial dentro del paquete, no servicios independientes.
El núcleo define las interfaces; cada ejecutable inyecta los adaptadores.
Las vistas reciben progreso, resultado y causas de error tipadas (puerto
ambiguo, ocupado, incompatible, copia incompleta, escritura indeterminada).
La cancelación es cooperativa. Solo una operación por dispositivo; una
desconexión invalida los puertos y la sesión. No reconectar por nombre.

La [ABI v1](ABI.md) ofrece trabajos offline con consulta de estado y cierre.
La frontera completa prevé identificadores de trabajo, consulta de eventos,
cancelación y liberación explícita. Negociar versión antes de abrir un trabajo.
Copiar entradas prestadas antes de devolver el control; liberar salidas en
la biblioteca que las creó. No cruzar excepciones ni exponer referencias
Rust. Los hilos de E/S usan colas acotadas; saturación de datos cancela el
trabajo, el progreso se puede agrupar. Cerrar espera la terminación de los
productores antes de liberar recursos. El audio no pasa por la cola de la UI.
En móvil, Kotlin vía JNI y Swift vía C abren el puerto y entregan fragmentos
y desconexiones con el ID de apertura. Un trabajador nativo consume la cola
de envíos de Rust y devuelve éxito o error por ID. El éxito del envío local
no confirma recepción del FM‑1. Descartar callbacks de aperturas anteriores.

| Interfaz | Responsabilidad |
|---|---|
| `MidiLink` | Enumerar pares entrada/salida del mismo dispositivo, abrir, enviar bytes, entregar fragmentos y notificar desconexión. Sin interpretación de H1. |
| `ImageStore` | Escribir en privado, verificar, publicar sin reemplazar y reabrir sin hardware. |
| `H1Codec` | Seleccionar perfiles de lectura y escritura por separado. Transformaciones puras sobre bytes, sin MIDI ni archivos. |
| `Library` | Índice local reconstruible de capturas, canciones y derivados. Identificadores estables independientes de rutas y puertos. |
| `Renderer` | Convertir una revisión de canción en bloques PCM para escucha o WAV. |

### Contrato del estudio (objetivo incremental)

* **Documento**: `sessionId`, revisión activa inmutable, padre, versión del
  adaptador y `editor-info` generado al reabrir el JSON. Rust aporta también
  límites, etiquetas H1, capas efectivas, notas con ID de evento local a la
  revisión, tiempos y pérdidas de entrega. No inferir disponibilidad por
  extensión ni desde un nombre de puerto. Datos futuros ausentes → indicar
  desconocido o desactivar esa función, no suponer valores de otra versión.
* **Vista**: herramienta, capa ID, parte, selección de evento/posición, foco,
  zoom y desplazamiento pertenecen a la ventana. Cambiar herramienta no llama
  a `sequence`; cambiar de parte no llama a `toggle`. La selección de nota
  lleva revisión de origen. En una operación estructural reubicar por el
  resultado del comando, no por igualdad de máscaras. Si cambia documento,
  descartar selecciones anteriores. Sólo habilitar edición del patrón activo.
* **Intención**: `revisar(base, cambios)` → validar en Rust, construir y
  reinterpretar, publicar sin reemplazo, volver a abrir y confirmar revisión.
  Bloquear intentos simultáneos de mutación en la sesión. Si cambió la base,
  rechazar y ofrecer recargar o guardar variante. Fallos antes de publicación
  dejan base y borrador; tras publicar y antes de confirmar dejar candidato
  recuperable, no cambiar el puntero hasta validar. Deshacer cambia puntero.
* **Trabajos**: `(jobId, sessionId, revisionId?, dispositivoAbierto?, destino?)`
  inmutables. Una cola serial por puerto, otra por motor global; una sola
  salida audible. Cada tarea tiene etapa, progreso opcional, cancelabilidad,
  resultados por archivo y error con código y remedio. Progreso no es éxito.
  Al cambiar de sesión o detener, invalidar generación del reproductor antes
  de cancelar; consumir fin y limpiar temporales aunque el resultado ya no
  pueda mostrarse. Las entregas en curso conservan la revisión original.
* **Puente Linux**: hoy se invoca `fm1-h1` empaquetado con argumentos
  separados y estado de salida; `editor-info` es JSON y la [captura](TRANSFER.md)
  usa eventos JSON por línea con `v`, `job`, `seq`,
  `kind` (`stage`, `progress`, `artifact`, `done`, `error`, `cancelled`)
  y carga acotada. Un terminal por tarea; falta de terminal, versión nueva
  o salida discordante exige reconciliar destinos, nunca reintentar a ciegas.
  No usar mensajes traducidos como contrato. La ABI móvil proyectará los
  mismos estados; no transportar muestras PCM por JSON.
* **Lectura**: puerto confirmado → reserva → bytes → fin confirmado →
  publicación del ZIP → verificación offline → conversión opcional → JSON.
  Durante una publicación esperar su resultado; cancelar sólo etapas aún
  no comprometidas. Una publicación fallida tras renombrar puede haber dejado
  archivo: releer y señalar durabilidad pendiente si falló la sincronización.
  Cerrar espera liberación o informa caducidad; no conectar por nombre tras
  suspensión. En Linux todos los clientes compatibles (GUI vía CLI, CLI
  directa y Python heredado) deben tomar el mismo bloqueo de sistema por
  par físico normalizado antes de consultar, hasta liberar y cerrar. Ante
  alias sin resolución, bloquear conservadoramente todo el backend. Usar
  bloqueo global compartido para pares resueltos, exclusivo para desconocidos,
  y después el del par. La reserva G1 sigue siendo necesaria: otros clientes
  no cooperan y SysEx heredado carece de reserva.
* **Caída del padre**: antes de ejecutar el hijo, persistir en privado la
  intención con ID, propietario, entradas, rutas previstas y etapa. El hijo
  adquiere bloqueo de trabajo y verifica la intención antes de operar, registra
  temporales y fases de publicación con huellas previstas y confirmadas.
  Al reiniciar, si el hijo mantiene el bloqueo mostrar «En curso» y no tocar
  archivos. En otro caso adquirirlo e invalidar arranques tardíos antes de
  reconciliar por huella y evidencia de publicación. Ante destino ajeno o
  atribución incierta no borrar, no declarar éxito ni reintentar solo.
* **Audio**: WAV en proceso limpio y PCM de 24 bits a `aplay`. El
  [transporte](TRANSPORT.md) separa render y salida con reloj estimado
  acotado por los cuadros entregados, sin medir latencia física.
  Buscar en PCM completo conserva las colas anteriores al
  salto; repetir intervalo no cambia el modelo. Clave de caché por contenido
  de revisión, motor, MASTER, tasa y política de final. Nunca reutilizar
  audio parcial o de otra revisión. Limpiar caché privada al cerrar o recuperar.

### Persistencia recuperable (objetivo, no cambio de `song/1`)

En Linux el [catálogo](CATALOG.md) reindexa `.fm1/takes` y conserva los
objetos aparte. Las sesiones de edición usan un directorio privado por
apertura: `session.v1` con generación y revisión activa, `branches.v1`
con el árbol al editar y JSON autónomos con huellas verificables. El
bloqueo de escritor y la generación impiden aplicar una revisión obsoleta
desde otra ventana. Se publican registros completos por cambio de nombre;
la resistencia a cortes eléctricos en el sistema de archivos sigue sin certificar.

Separar archivo grande de **contenido** por SHA‑256 y registro pequeño de
**toma** por identificador único. Cada toma conserva su manifiesto propio,
fecha de captura e importación separadas, alcance, evidencia de verificación
y referencia de contenido. Guardar originales independientes incluso si el
catálogo deduplica. Una exportación de toma reconstruye su par exacto con
el manifiesto de esa ocasión. Una referencia de colección no posee archivos.
Para revisiones, JSON autónomo más registro de ID único, padre, huella,
acción, instante y estado de confirmación. Registros locales separados del
JSON portable; no incluir rutas privadas al compartir.

Escribir archivo primero, registro después y puntero de sesión al final
con exclusión y control de versión. Actualización atómica de cada registro;
el índice de búsqueda es derivado. Al iniciar, bajo bloqueo de sesión,
releer confirmados y verificar huellas, detectar padres ausentes o ciclos,
ofrecer candidatos íntegros huérfanos sin inventar parentesco; aislar lo
dañado. No limpiar archivos de otra ventana. Reindexar no modifica originales.
Migración aditiva: aceptar `colección/<hash>.zip` y `session-*/NNNNN.json`
existentes; registrar sólo evidencia presente, nunca deducir tomas idénticas
perdidas, orden de ramas ni fecha de captura por mtime. Antes de importar,
persistir bajo bloqueo la correspondencia `(id de raíz, ruta relativa
legada, huella de archivo) → ID reservado`, fuera del índice reconstruible.
Al repetir completar el mismo registro o confirmar el existente; no unir
dos rutas por contenido ni reasignar una raíz trasladada sin confirmación.
Mantener lectura
anterior hasta demostrar recuperación en copia de prueba.

### Integración por plataforma

* Linux primero: probar `midir` con ALSA,
  habilitar SysEx y sacar la recepción de la ruta de dibujado. Windows y
  macOS reutilizarán el enlace si sus respectivos backends pasan las pruebas.
* Android: `android.media.midi` mediante un adaptador Kotlin. iOS: CoreMIDI
  mediante Swift. Copiar el búfer prestado de Android y convertir UMP SysEx7
  a flujo MIDI 1.0 cuando corresponda en CoreMIDI, sin mezclar grupos.
  Ambos entregan bytes MIDI 1.0 al mismo núcleo, sin pasar
  por texto. El móvil es el host USB y el FM‑1 el periférico. Comprobar
  alimentación, cable, compatibilidad USB, permisos y comportamiento al
  suspender. Sin ejecución en segundo plano como requisito.
* No depender de procesos externos, rutas globales ni enlaces duros en móvil.
  Guardar primero en el almacenamiento privado de la aplicación; importar y
  exportar copias mediante los selectores de documentos de cada plataforma.
  No presentar un envío a otro proveedor como verificado sin poder releerlo.

## Dos protocolos, dos tipos de copia

La orden heredada `F0 7D 68 31 4C F7` produce un `LoopCapture` `.syx`
parcial. Conservar sus tramas y validar el orden H/D/E, tamaño y CRC del
H1LP; X cancela. No incluye todo H1SG ni el estado de instrumentos. No
completar huecos con supuestos ni usar `.syx` como imagen restaurable.

La extensión nueva produce un `FlashSnapshot` completo. Su versión es
independiente del mapa de flash, los formatos musicales y el contenedor local.
Una petición `INFO` sin respuesta no demuestra que sea H1 antiguo: distinguir
«sin respuesta» de «solo bucle confirmado». Nunca degradar `dump` a `backup`.

### Adquisición previa con M‑Flasher

[M‑Flasher](https://github.com/jvitkauskas/m-flasher/blob/main/docs/usage.md)
es una herramienta externa. Puede solicitar el cambio de modo por MIDI;
la lectura posterior usa el modo de descarga USB de la ROM. El Companion
solo importa sus archivos. No instala cargadores ni ejecuta M‑Flasher.
En el checkout, `base/bsp/chip/usb.c` reconoce la solicitud de cambio y
`base/device/main_fm1.c` la atiende. Falta validar la ruta en cada versión
instalada. La transición no incluye la RAM no guardada; arrancar H1 de nuevo
puede limpiar historial. Ver el procedimiento de [P0](PLAN.md#p0).

`import` conserva el `.bin` sin modificar. Si se aporta el JSON, comprobar
modelo, tamaño y `sha256` contra el binario. Registrar por separado origen,
coincidencia de hash, comparación con otra lectura y perfil detectado. Un
JSON ausente no impide archivar; si discrepa, aislar la importación como
conflictiva. Ni el tamaño ni el nombre FM‑1 prueban que sea H1. No usar
metadatos externos como permisos. Conservar originales privados; importar
solo los campos descriptivos necesarios, sin reproducir claves ni datos de
fábrica en informes, registros o ejemplos.

### Contrato objetivo de lectura

El [contrato G1 v1](../firmware/g1/README.md) fija las operaciones actuales
por páginas. Los requisitos siguientes también guían futuras versiones.

1. Abrir la entrada antes de transmitir y asociar ambos extremos al mismo
   dispositivo. `INFO` devuelve versión de protocolo, capacidades, geometría,
   identificador de mapa, límites y versión de H1 si se conoce. No reservar
   códigos numéricos hasta contrastarlos con el despachador real de fm1-base.
2. `BEGIN_READ` concede una sesión exclusiva con caducidad solo si no hay
   mutación en curso. Rechazar si hay una toma abierta. Bloquear todos los
   escritores (estado, registro, calibración, diagnóstico, actualización) y el mantenimiento de
   flash, no solo el guardado de notas. No forzar un guardado. Declarar qué
   estaba pendiente en RAM al comenzar o rechazar si no puede determinarse.
   La imagen describe almacenamiento persistido, no una captura de RAM.
   Mostrar el bloqueo de edición en el instrumento, rechazar nuevas tomas y
   cambios persistibles mientras dure y reanudar la edición y el autoguardado
   normal al liberar la sesión, sin descartar los cambios que ya había.
3. `READ` por dirección y longitud, una solicitud pendiente. Correlacionar
   sesión, número de solicitud, operación, posición y longitud. Codificación
   SysEx de 7 bits, CRC‑32 sobre cabecera y carga binarias. Reensamblar tramas
   fragmentadas, separar mensajes MIDI intercalados, acotar buffers y validar
   antes de aceptar. Repetir solo lecturas idénticas con plazo y número
   finitos por inactividad y progreso; duplicados no avanzan dos veces. Una pérdida de sesión exige
   reiniciar la captura. El límite se negocia según ambos sentidos del enlace.
4. `END_READ` confirma sesión, tamaño y CRC integral calculado en el dispositivo
   de forma incremental, por orden y sin contar reenvíos. Verificar cobertura exacta, CRC y respuesta
   final antes de publicar. Ante error enviar `ABORT` si es posible. El
   dispositivo libera el bloqueo también al expirar el plazo sin tráfico
   válido, incluso si desaparece la aplicación. No conservar sesiones a
   través de un reinicio.

Los detalles de campos, trazas de referencia y tiempos medidos serán el
contrato compartido por C y Rust antes de implementar el protocolo. El
firmware solo transporta bytes y arbitra el almacenamiento. Los permisos
son los de [flash.md](flash.md), no los que solicite una imagen.

**Lectura física:** para la placa de referencia son 1.048.576 bytes desde
offset cero. `plat_data()` solo da ventanas y XIP puede transformar los datos.
Evaluar la lectura física del BSP (`fl_read`, RAM en bloques de hasta 256
bytes) dentro de la plataforma, con propagación de errores; no rellenar huecos
ni confundirla con el backup de objetos. El simulador RFM1 usa otro mapa.

## Conservación local

Una captura es una unidad inmutable con `flash.bin` (offset cero, sin
cabeceras añadidas) y `manifest.json` versionado. El manifiesto registra ID
de captura, fecha UTC, modelo e identidad disponible, firmware, mapa,
geometría, estado pendiente, versión de protocolo, longitud, CRC del
dispositivo si lo hay, procedencia y SHA‑256 local del binario. Exigir
campos de sesión y CRC para capturas nativas; en las externas no simularlos.
Añadir `manifest.sha256` sobre los bytes exactos del JSON. Ausente significa desconocido;
un nombre de puerto no es un número de serie. Comparar binarios, no fechas.

Escribir el conjunto en una ubicación temporal única del mismo volumen, cerrar,
sincronizar y releer; publicar como unidad con una operación que no sustituya
el destino y sincronizar el directorio donde sea posible. Si el proveedor no
lo garantiza, usar almacén privado con registro de publicación transaccional.
Tras una caída, ignorar temporales y entradas incompletas. `verify` comprueba
integridad del manifiesto, esquema, geometría frente a longitud y mapa
conocido, CRC aplicable y hash sin usar el decodificador musical. Una imagen
externa sin manifiesto se conserva como importación de procedencia no
verificada. Los hashes detectan cambios, no autentican el origen.

## Interpretación y biblioteca

Para H1 `144e131` usar como referencias `app/app.h`, `app/app.c`,
`base/device/storage.c`, `core/h1.c` y `core/synth.c` del checkout opcional.
Fijar también revisiones de submódulos en las pruebas. No depender en
ejecución de `repos/h1/`, que está ignorado por Git.

* Leer el almacén A/B y los cuatro segmentos del registro circular según
  la política de arranque de esa revisión. Validar límites, longitudes,
  integridad, secuencias y versiones antes de interpretar H1LR, H1LP y H1SG.
  Diferenciar registro vigente, anterior, abandonado, dañado y desconocido.
  Un segmento puede contener varios registros; no equivale a una canción.
* La biblioteca presenta solo la canción vigente de cada captura. Los
  registros internos del anillo sirven para seleccionar el estado activo,
  no para crear canciones adicionales. Guardar procedencia por campo
  (captura, offset, versión y registro).
* Una canción editable es una revisión derivada con referencia al original,
  datos musicales y disponibilidad explícita de cada componente. Las ediciones
  generan nuevas revisiones. Desconocidos se conservan en origen; si no se
  sabe reconstruirlos sin pérdida se bloquea la escritura. El catálogo no es
  la única copia de la música.

## Reproducción

El compositor local `buildRenderInput(revisión, perfilMotor)` toma **la
revisión seleccionada**, aplica sus ediciones sobre los componentes de origen
y genera en memoria estado y H1LP/H1SG para la API C. Valida versiones y
rangos y devuelve también ajustes sustituidos. Sin ediciones puede reutilizar
blobs validados. Si una edición no puede representarse, informar del error,
nunca reproducir silenciosamente el original. Esta conversión no construye
registros A/B ni H1LR, no necesita un dispositivo y no depende del escritor
de sectores de P6. La preescucha, MIDI y WAV identifican la misma revisión;
las cachés distinguen además el motor y los parámetros de reproducción.

El exportador MIDI describe las pérdidas de representación (por ejemplo,
efectos, timbres y límites de canales). Para audio H1, enlazar una revisión
fijada del núcleo C99 mediante una interfaz C pequeña. Desde un perfil
validado, ejecutar `h1_init(44100)`, `h1_state_load` y `h1_loop_load` con
H1LP y su H1SG contiguo. Comprobar retornos y descartar la instancia si
falla la carga. Arrancar PLAY, fijar MASTER y avanzar el reloj de control
y `h1_render` coordinadamente como en `port/host/main.c`. Producir PCM
estéreo de 24 bits en `int32_t`, con conversión explícita para escucha y WAV.
La referencia de escucha y WAV es la mezcla digital **después** de la
curva MASTER, límite de volumen y suavizado de `app_render()` en `app/app.c`.
`h1_render()` solo da la señal previa. Registrar el MASTER elegido si no se
conoce el original. No modelar el altavoz. Definir modo LOOP/STEP/SONG,
número de vueltas y cola de efectos; alimentar ambos destinos con el mismo
flujo. Un `.syx` solo permite aproximar lo que
falta con valores explícitos, aunque se use el motor original. El estado
global del motor exige un único trabajo activo y reinicio
entre canciones. Probar ambos puntos de señal con un banco C independiente:
el puerto host estándar no carga esos blobs desde su guion y su WAV cuantiza
a 16 bits. La preescucha genérica se etiqueta por separado.

## Restauración: capacidad separada y posterior

La primera extensión no implementa borrado ni escritura. Para habilitarlos:

1. Rechazar RAM pendiente o desconocida y tomas abiertas. Verificar origen
   y compatibilidad del codificador con el destino. Obtener
   copia previa verificada del destino. Construir un plan de sectores
   completos sobre esa base y mostrar qué datos se perderán. Cargar una
   canción exige reconstruir registros, secuencias y CRC, no copiar offsets
   de otra imagen. Preservar datos ajenos a la operación.
2. Tras confirmar, entrar en modo exclusivo de restauración y comprobar de
   nuevo identidad, RAM limpia, mapa y contenido de base antes del primer
   borrado. Ante discrepancia invalidar el plan. El
   firmware valida cada operación contra su propia tabla. Sin órdenes de
   escritura física arbitraria. Rechazar cualquier cruce de límite completo.
3. Escribir y verificar por relectura. Ante respuesta perdida no repetir
   ciegamente: marcar estado indeterminado. Mantener el autoguardado bloqueado
   hasta recargar desde flash o reiniciar en recuperación, también tras
   desconexión. Verificar nuevamente el estado cargado tras reiniciar.

Una escritura multisector no es atómica. Antes de habilitarla hay que demostrar
cómo reconocer y recuperar un corte de alimentación **antes** de que H1
arranque con datos mezclados o borre registros. Si no existe esa garantía,
solo se permite simular la restauración. El mapa actual **no reserva un
marcador de recuperación**. Un diseño futuro debe localizarlo fuera de los
sectores reemplazables en un mapa versionado de uso interno del firmware,
demostrar que sobrevive a fallos durante su propia
actualización y consultarlo antes de `ring_start()` y de cualquier limpieza.
No apropiarse de sectores aparentemente vacíos ni ampliar permisos del cliente.
