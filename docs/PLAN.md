# Plan de implementación

Objetivo inicial: **preservar la música antes de modificar el dispositivo**.
La CLI Python conserva el bucle `.syx`. La CLI Rust ya permite importar
imágenes externas, extraer la canción vigente y escuchar o exportar el
arreglo LOOP/SONG. Con [G1 0.1.0](../firmware/g1/README.md) permite identificar
el firmware y descargar la flash completa por USB‑MIDI.
Este plan desarrolla la [especificación](SPEC.md)
y aplica la [arquitectura](ARCHITECTURE.md) y las [decisiones de implementación](IMPLEMENTATION-DECISIONS.md).

Hay dos rutas paralelas desde P1: **importar → interpretar → escuchar en
PC** (P4–P5) y **descargar directamente por MIDI** (P2–P3). Ninguna necesita
esperar a la escritura (P6) o al despliegue móvil (P7).

Cada etapa termina con evidencia reproducible (revisiones, comandos, resultados
y limitaciones). Usar datos sintéticos o del simulador en Git. Las capturas
del usuario permanecen locales. Los nombres de comandos nuevos son propuestas.

### Evidencia local · 2026-12-19

* P0–P3: H1 0.4.0 identificado y preservado antes de instalar G1
  (`2218b7c30a84c19b36029a4666a9285fcbe60cf6`). En un FM‑1, dos `dump`
  de G1 (19,1 y 18,9 s) verificados offline coinciden byte a byte con una
  lectura física de M‑Flasher. Arranque y datos fuera de la aplicación
  idénticos a H1. Quedan pruebas de interrupción y autoguardado en placa.
* P4 en curso: `songs list`, `songs extract` y biblioteca de capturas por
  colección. Ambas imágenes H1 y G1 muestran el mismo registro vigente
  y ningún histórico adicional. MIDI, WAV y componentes extraídos coinciden.
  Los casos de historial, corrupción y reconstrucción del catálogo se prueban
  con `cargo test --locked --test flash`.
* P4a/P4b: `capture` en G1 y `project` sobre la imagen previa H1 producen
  los mismos datos musicales. El [proyecto](PROJECT.md) reabierto genera
  SMF y WAV idénticos a los extraídos de H1. En una copia de prueba, al
  transponer una capa dos semitonos se modificaron sus 64 ataques en SONG
  y sus liberaciones, manteniendo las otras pistas y la duración (40 s).
  Cambiar solo el primer control de esa capa modificó el PCM. Esto comprueba
  la conversión frente al motor local, no la fidelidad respecto a la placa.

* P5 · STEP: edición de notas y acordes, rejilla, compases, tempo, swing,
  escucha y exportación locales. Pruebas sintéticas de máscaras SONG,
  7/8, límite de 64 pasos y duración PCM. En una copia del proyecto real,
  LOOP → STEP con nota en capa 1 → LOOP reproduce el MIDI y WAV iniciales
  byte a byte. Falta comparar con una ejecución física del patrón.

* P3 · Dos cancelaciones con SIGINT a 64 KiB en G1 0.1.0, sin publicar
  archivos; siguiente lectura completa idéntica a la referencia. Quedan
  desconexión física y comprobación directa de autoguardado.
* P5 · Revisiones de mezcla, instrumentos, ADSR, LFO, FX y partes SONG.
  En copias de la canción real se comprobó el cambio de PCM por separado
  al editar volumen, instrumento y efectos.

* P6 · `simulate` compara dos ZIP G1 verificados en RAM. Se probaron
  diferencias en los límites protegidos, cambios de estado y dos copias
  reales idénticas. La identidad de firmware no distingue unidades físicas.
  Pendiente la sustitución aislada de canción y la recuperación tras cortes.
* P7 · [Flutter Linux](../desktop/README.md) compilado en release: apertura,
  captura cancelable, biblioteca, verificación, simulación, mezcla, arreglo,
  STEP, historial local, escucha y exportación. Apertura visual comprobada
  con el proyecto real. Falta validar de extremo a extremo los diálogos
  nativos y el flujo de captura desde la GUI en equipos diferentes.

* P5/P7 · Editor gráfico de notas LOOP por capa. En la copia real, 46 de
  56 ataques tienen liberación inequívoca. Insertar una nota produjo ocho
  ataques en SONG; al quitarla se recuperaron el JSON equivalente y los
  archivos MIDI y WAV idénticos a los originales.

## Orden vigente · estudio y conservación

La siguiente iteración de U5 se rige por el [plan móvil](MOBILE-PLAN.md).
Amplía UC40 con edición no destructiva en teléfono. La evidencia siguiente
describe el punto de partida y no certifica las nuevas funciones.

### Evidencia local · 2026-12-20 · hasta `68d6cd2`

* **U1**: estudio Linux integrado. En la aplicación compilada a 1280×720
  con el tema 5×10, editar, deshacer, bifurcar y deshacer produjo los índices
  0→1→0→2→0. Recorrer las cuatro vistas conservó ese árbol. Pendientes
  accesibilidad con ayudas reales y recorrido con músicos.
* **U2**: [captura JSONL, arbitraje y recuperación](TRANSFER.md), más
  inspección `.syx`. Ensayos de desconexión y ACK perdido con transporte
  simulado; procesos y publicación en disco reales. Falta repetir con la
  placa, permisos reales y autoguardado después de desconectar.
* **U3**: [tomas y migración](CATALOG.md), verificación por huella y
  revisiones con ramas. Probados escritores concurrentes, pérdida del índice
  y límites de escritura. Las dos imágenes G1 dieron cero bytes distintos.
  Falta verificar otro soporte físico y cortes de alimentación.
* **U4**: [escucha y A/B](TRANSPORT.md), edición y entregas. SIGINT durante
  la escritura del WAV dejó el directorio de prueba vacío. El [banco C](FIDELITY.md)
  confirmó los 1 764 000 cuadros del tema y el lector MIDI independiente
  contó 329 ataques originales y 337 editados. Corregido Solo en capas que
  H1 descarta. El reloj no mide la latencia de salida física.
* **U5 parcial**: [ABI y cliente móvil offline](ABI.md), 100 ciclos en Linux.
  `h1_init` solo deja estado residual; escritorio aísla cada render.
  En [Android 15 x86_64](ANDROID.md) (`7ea29e7`), el emulador con KVM
  permitió importar un BIN sintético, recuperar la sesión tras cierre forzado,
  exportar MIDI y JSON idénticos a Linux y reimportar el JSON. APK ARM64
  compilado. Pendientes teléfono físico, audio reiniciable y USB en móvil,
  iOS y Windows/macOS.
* **U6**: [simulación en RAM](SIMULATION.md) de datos de usuario y de canción.
  En el ZIP G1, el proyecto original no cambió bytes y pasar de 120 a 125 BPM
  cambió nueve en el sector `0xFC000`. UC44–45 siguen reservados.

Validación Linux: `cargo test --locked` (22), `cargo test --release --features
midir --locked` (29), `python -m unittest discover -s tests` (5), Flutter
[escritorio](../desktop/README.md) (39 con referencia) y móvil (6 con FFI).
Ambos paquetes Linux release contienen, respectivamente, la CLI y la biblioteca
compiladas por Cargo, cotejadas por SHA-256.

Las etapas P0–P7 de abajo son criterios técnicos, no la cola de trabajo.
Estas entregas U siguen la [revisión independiente](STUDIO-REVIEW.md) y
ordenan lo que falta desde `ffee74d`, sin volver a crear
las funciones operativas. Contratos: [casos](USE-CASES.md), [interfaz](UI.md),
[arquitectura](ARCHITECTURE.md) y [riesgos anteriores](ADVERSARIAL-REVIEW.md).
Cada U se puede integrar por partes. Conservar acceso a las operaciones
anteriores; no sustituir funciones por botones de maqueta.

| Orden y dependencia | Alcance | Condición de salida adicional a las pruebas UC |
|---|---|---|
| U1 · P7 Linux, puente existente | Estudio adaptable, transporte y acceso a archivos persistentes, herramientas Arreglo/Notas/Pasos/Mezcla, capa compartida, inspector, modo independiente. UC01,18,21–33,39. | Navegar no crea revisión ni cambia modo. Probar dos capas homónimas, selección y edición de parte, patrón inactivo, vuelta tras deshacer, ventana estrecha y teclado. |
| U2 · P3/P7, independiente de U1 | Trabajos tipados, permisos, origen y alcance, sólo copia o conversión, cierre y recuperación. UC02–08,41 y guía UC46. | Pruebas 1,6,7 sobre ZIP/JSON nativos. Fallos antes y después de publicar, padre caído con hijo vivo, pérdida de ACK, contención GUI/CLI/SYX y desconexión. Probar autoguardado en equipo de prueba. |
| U3 · P4, tras U2 | Biblioteca, tomas y ramas persistentes, migración, importación, verificación, ficha y lotes. UC09–15,17,34–35,46 y metadatos de UC16. | Prueba 10 y parte de archivo de 4. Dos ventanas, migración interrumpida y repetida dos veces, reconstrucción sin duplicar, permisos y disco lleno. Cotejar imágenes y segundo soporte. |
| U4 · P5, integración tras U1–3 | Editor detallado, máscaras, límites, navegación temporal, salida de audio y exportación con pérdidas visibles. UC16,18–38 en D y C según destino de cada UC. | Completar A/B y prueba 4. Pruebas 2,3,7–9 con MIDI independiente y banco C, reloj, cancelación tardía y A→B→A. No declarar paridad sin referencia. |
| U5 · P1/P7, ensayo ABI en paralelo a U2 | Validar ABI y motor reiniciable; verificar Windows/macOS y construir flujos móviles de UI M sobre U2–4. UC01–07,09–15,18–20,35–41,46. | Prueba 5, 100 ciclos por plataforma, hardware y accesibilidad reales. Marcar pendiente cada plataforma sin evidencia; no bloquear entregas Linux. |
| U6 · P6, aislada | Mantener UC42 sólo en RAM; investigar UC43 tras U3–4. UC44–45 reservados, fuera de producto. | No hay paso de simulación a escritura. Sin identificación de unidad, permisos y recuperación demostrados en placa de prueba, detenerse en simulación. |

En cada entrega: pruebas específicas de Rust con y sin MIDI si cambia el
núcleo; para Flutter, formato, análisis, pruebas de widgets y paquete Linux.
Comprobar apertura del tema de referencia sin alterar el original. Antes de
declarar completa la experiencia, recorrer las tareas con músicos y los
criterios de acceso de UI. Un caso reservado no cuenta como entregado.

## P0
### Preservar el punto de partida y medir los límites · RF‑01, 03, 06, 19

1. Mantener operativa la CLI y probar la reapertura del `.syx` con el FM‑1
   desconectado. No instalar firmware para obtener la primera copia en el
   único dispositivo que contiene el original. Si H1 no permite leer la flash,
   declarar la limitación y usar simulador y equipo de prueba para desarrollar.
   `ring_start()` de H1 `144e131` borra segmentos no vigentes al arrancar.
   Una actualización puede destruir historial antes de la primera lectura.
   El comando MIDI heredado del bucle no resuelve la copia íntegra.
2. **Copia inicial externa:** verificar primero en un equipo de prueba que
   la versión instalada permite pasar directamente a modo de descarga de
   [M‑Flasher](ARCHITECTURE.md#adquisición-previa-con-mflasher) sin arranque
   normal intermedio. Comprobar efectos de entrada y salida. Distinguir entre
   preservar la flash tal como está y guardar primero cambios en RAM: cerrar
   una toma puede escribir y desplazar historial. No forzar ese guardado.
   Si hay una toma abierta o dudas sobre RAM pendiente, detenerse y resolver
   qué versión se debe conservar. Usar solo la función de copia completa, sin
   instalar ni restaurar. Obtener dos lecturas reales independientes sin
   arrancar H1 entre ellas (no guardar dos veces un búfer en caché).
   Conservar ambos pares `.bin`/`.json`; validar modelo, SHA‑256 y tamaño
   de 1.048.576 bytes, comparar bytes y guardar en otro soporte antes de
   volver al arranque normal. Si no puede demostrarse la adquisición, marcar
   pendiente la preservación del original y bloquear cambios de firmware en
   esa unidad. Continuar con datos sintéticos. No confundir stock con H1.
3. Partir de H1 `144e131`, fm1-base `548a2b0` y BSP `078a38e`; documentar geometría, accesibilidad
   real de todos los sectores, escritores, efectos del arranque y diferencias
   entre el simulador y la placa. Medir límites SysEx de entrada y salida,
   memoria, tiempo de bloqueo y capacidad de compilar el firmware de destino.
4. Preparar un corpus reproducible: captura heredada de 51 notas, imagen
   sintética con patrones por sector, casos vacíos y dañados y trazas MIDI
   fragmentadas. Definir resultados esperados independientemente del lector.

**Salida:** matriz de capacidades y obstáculos, corpus de prueba y
regresión de Python en verde. Si la lectura física completa no es posible,
RF‑02 queda bloqueado; un volcado parcial no lo satisface.

## P1
### Prueba vertical del lenguaje · requiere corpus P0 · RF‑01, 04, 06, 19–21

* Crear una biblioteca Rust independiente de la UI y una CLI Linux. Probar
  enumeración, conexión inequívoca, captura heredada y validación offline.
  Comparar bytes, eventos, tempo y errores con el corpus. Mantener Python
  como herramienta de referencia hasta la paridad de sus comandos.
* Implementar `import` y `verify` locales antes de exigir la extensión H1.
  Probar binario solo, par válido, JSON ajeno o corrupto, stock, H1 y
  formato desconocido. Reusar este almacén para las descargas de P2.
* **Audio en PC, en paralelo:** compilar el motor C de H1 y generar WAV
  con estado y canción conocidos del simulador, sin pasar por MIDI ni por
  TiMidity++. Construir una referencia C de la misma revisión que cargue
  los blobs y capture PCM de 24 bits antes y después de MASTER sin pasar
  por el enlace Rust. Comparar A→B→A con arranques limpios, también tras
  error de carga, cancelación y colas de efectos. Exigir reinicio en proceso
  para móvil. No declarar fidelidad si solo coincide la salida previa.
* Reutilizar el núcleo mediante ABI C en una pantalla Flutter Linux que abra la misma
  captura. Probar en Android e iOS un esqueleto que importe la captura y
  intercambie SysEx por el adaptador de plataforma, cancele y cierre.
  Compilar Rust+C para Android ARM64 e iOS físico y generar WAV offline.
  Registrar SDK, versiones mínimas, dependencias y qué pruebas exigen
  equipo físico, macOS y Xcode. No esperar a la GUI completa para detectar
  una dependencia incompatible.

**Salida para P2:** biblioteca y CLI de prueba en Linux sin Python instalado.
El audio y las pruebas de GUI avanzan en paralelo sin retrasar la copia.
Exigir evidencia del enlace y registro de riesgos antes de ampliar cada GUI. Sin hardware
móvil, marcar la plataforma pendiente, no validada. Si falla la frontera
nativa, resolverla o revisar [la decisión](ARCHITECTURE.md) antes de migrar.

## P2
### Contrato y simulación de lectura · depende de P0 y P1 · RF‑01–06, 11, 14

* Publicar el contrato de bytes y vectores compartidos: identificación,
  versiones, sesión, límites, empaquetado, CRC, errores, expiración y cierre.
  Probar en C y Rust contra vectores calculados independientemente.
* Implementar `info`, `dump` y `verify` en Rust frente a un dispositivo
  simulado. Modelar persistencia, cambios pendientes y exclusión de escritores.
  Ampliar el almacén de P1 con metadatos de sesión y validación de captura
  nativa sin exigir un formato H1 conocido.
* Inyectar duplicados, pérdidas, ruido MIDI, sesión antigua, tamaños erróneos,
  CRC inválido, cancelación, falta de espacio, destino existente, caída del
  proceso y desconexión incluso al finalizar. Alterar solo los metadatos,
  intentar editar durante la descarga y medir el cierre frente al timeout.

**Salida:** el binario coincide byte a byte con la entrada del simulador;
ningún fallo publica una copia incompleta ni pisa una previa. `verify`
detecta alteraciones sin FM‑1. La sesión caduca y el simulador vuelve a
guardar normalmente. No hay comandos de escritura.

## P3
### Primera entrega de flash en Linux · depende de P2 · RF‑01–06, 14

* Implementar el servicio C de solo lectura en un cambio versionado del repo
  H1, fijar los commits correspondientes en el Companion y probar la misma
  lógica en host y placa de pruebas. No basar una entrega en cambios locales
  dentro de `repos/h1/`. Medir rendimiento y ajustar plazos y tamaños.
* Contrastar con un contenido conocido independiente, incluidos extremos de
  flash y zonas no musicales. Comprobar que ninguna escritura o limpieza se
  intercala, que se informa de RAM pendiente y que se recupera el autoguardado
  tras cancelación, timeout y desconexión.

**Aceptación:** dos descargas completas estables idénticas, verificación
offline de ambas, cancelación sin publicación y copia anterior intacta.
Registrar por variante de chip y firmware qué se ha probado. No extrapolar
al dispositivo original sin resolver antes la preservación de P0.

## P4
### Organizar la canción vigente de cada copia · requiere importación P1 · RF‑07–11, 19

* Implementar `inspect`, `songs list` y `songs extract` por perfil. Generar
  casos de referencia con H1: A/B, registro antiguo, giro de secuencia,
  toma interrumpida, varias versiones, STEP, SONG y capas. Comparar con
  la selección de arranque del código real. La recuperación de guardados
  residuales del anillo queda fuera del alcance del producto.
* Incorporar biblioteca local, revisiones y procedencia por componente.
  Probar ausencia de estado contemporáneo, versiones desconocidas, pérdida
  del índice, reimportación y edición sin cambiar el hash del original.

**Salida:** el estado vigente coincide con H1 para los casos compatibles;
se explican los componentes ausentes y se preservan los archivos desconocidos.

## P5
### Exportación y audio · requiere lector P4 y motor P1 · RF‑16–18, 20

* Implementar `buildRenderInput` sin codificador de flash. Cambiar una nota
  y un ajuste de timbre en una revisión, comprobar que el MIDI refleja la
  nota y que el PCM de escucha y WAV coincide con la referencia editada.
  Reabrir el original y verificar que no cambió. Probar también el rechazo
  explícito de una edición incompatible.
* Igualar MIDI y preescucha del prototipo y probar archivos con un lector
  independiente. Contrastar tempo, compás, velocidades, capas, patrones STEP,
  sucesión de partes SONG y límite de canales, incluidos eventos simultáneos.
  Documentar diferencias de canales, timbres y arreglos.
* Integrar el motor C y comparar WAV y escucha contra el banco C de P1:
  tempo, duración, capas, silencios, STEP, SONG y efectos. Fijar antes
  las tolerancias por plataforma y comprobar reinicio entre dos canciones.

**Salida:** exportación offline y escucha identifican el motor usado y las
pérdidas. Conservar la CLI Python hasta tener paridad funcional comprobada.

## P6
### Restauración · depende de P3, P4 y validación de revisiones de P5 · RF‑12–15

1. Implementar primero simulación local: copia previa, plan por sectores,
   diferencias, compatibilidad y cancelación. Probar restauración de datos
   de usuario y carga de una canción sin perder ajustes ajenos.
2. Diseñar y demostrar recuperación persistente antes del arranque normal.
   Verificar espacio, desgaste y transiciones ante corte en cada borrado,
   página y cierre, incluido el marcador de recuperación. El mapa actual
   no le asigna espacio: exigir un diseño probado antes de escribir en placa.
   Si no es viable, detenerse en simulación.
3. En firmware de prueba, verificar la tabla de [permisos](flash.md) incluso
   frente a un cliente que omite validaciones. Probar cruces de región,
   desbordamiento, mapa incompatible, cambio de dispositivo, pérdida de ACK,
   desconexión y RAM pendiente o desconocida, incluso después de confirmar.
   Verificar bytes antes de reiniciar y selección musical después, distinguiendo
   limpieza prevista de pérdida de datos.

**Salida:** zonas protegidas idénticas, carga correcta tras reiniciar y
recuperación demostrada con la copia previa en placa de pruebas. No anunciar
éxito en estados indeterminados. Activación por perfil probado.

## P7
### Interfaces y distribución · incremental desde P1 · RF‑01–21

* Flutter Linux primero: conexión, copia, verificación y biblioteca. Añadir
  escucha y restauración solo tras superar sus etapas respectivas.
* Empaquetar Windows y macOS; después Android e iOS. Probar dispositivos
  físicos, alimentación USB, permisos, pérdida de foco, suspensión, falta de
  espacio, desconexión, archivos compartidos y audio fuera de la UI.
* Publicar por plataforma una matriz de funciones verificadas. Repetir
  aceptación de P3 antes de ofrecer capturas y de P6 antes de ofrecer
  escritura. Verificar instalación limpia, uso sin red, apertura cruzada
  de imágenes y avisos de licencia de las dependencias distribuidas.

**Salida:** cada función habilitada pasa los mismos casos de uso de la CLI;
las diferencias de soporte quedan explícitas.
