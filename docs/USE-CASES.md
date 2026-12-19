# FM‑1 Companion · Casos de uso

El músico quiere empezar otra canción en su FM‑1 sin perder ésta. Después, ya sin
el aparato, quiere reconocerla, terminarla y llevarla a un DAW o enviarla a otra
persona. **La unidad de trabajo es una canción, no un sector de memoria.**

Contrato de producto para el rediseño, con referencia al estado `ffee74d`.
[Requisitos](SPEC.md) · [Proyecto](PROJECT.md) · [Transferencia](flash.md) ·
[Plan](PLAN.md). Los casos son pruebas de aceptación propuestas, no resultados
de pruebas. Las funciones existentes se consultan en el [README](../README.md).

## Cómo leer y probar

* **D**: escritorio, músico que edita o archiva. **M**: teléfono/tableta,
  músico en movilidad. **C**: operador de CLI. Indican destinos del caso,
  no disponibilidad. **Base**: hay soporte al menos parcial en Linux;
  **Diseño**: exige desarrollo adicional; **Reservado**: prohibido en el
  producto actual. Toda la familia M es diseño. C incluye el cliente Python
  heredado sólo en UC08. Un caso Base también puede pedir mejoras.
* **P0**: preservar y poder recuperar; **P1**: trabajo musical habitual;
  **P2**: productividad o extensión. Las condiciones de seguridad se aplican
  siempre, incluso a P2. Cada fila se lee de izquierda a derecha: dado el
  contexto, ejecutar las acciones en orden, comprobar el resultado, repetir
  con el desvío indicado. Si falla una precondición se explica qué falta.
* **Copia**: imagen privada de flash y manifiesto, inmutable. **Toma**:
  ocasión en que se guardó, con fecha, origen y referencia al contenido.
  **Proyecto**: JSON autónomo de la canción vigente, incluidos datos H1
  y ajustes, sin firmware ni calibración. **Revisión**: versión local de
  un proyecto. **Entrega**: archivo derivado para escuchar o intercambiar.
  El historial procede exclusivamente de las decisiones del usuario en el PC
  o móvil. Nunca se muestran restos del anillo como canciones o revisiones.
* **Capa**: pista identificada por número, no por nombre de instrumento.
  **Parte SONG**: una vuelta del patrón con su selección de capas. **LOOP**
  y **STEP** son patrones alternativos conservados juntos. SONG organiza
  el activo; no es un tercer patrón. Un cambio de patrón afecta a **todas**
  sus apariciones. El índice interno de sonido `part` no es una parte SONG.

### Invariantes de todos los casos

1. Local, sin cuenta ni red; sólo USB‑MIDI para el aparato. M‑Flasher sólo
   aporta archivos externos. G1 v1 permite leer, nunca escribir. Escuchar,
   editar, simular y guardar no envían nada al FM‑1.
2. Separar integridad (qué se ha comprobado), procedencia (de dónde vino),
   compatibilidad (qué se entiende) y alcance (completa/parcial). Una huella
   calculada hoy no autentica el origen ni identifica físicamente la unidad.
3. Antes de publicar, validar en temporal privado. Nombre nuevo y publicación
   indivisible donde se admita; si el destino no lo garantiza, retener original
   local y comprobar la copia de salida antes de declarar éxito. Sin reemplazo
   implícito. Error o cancelación: identificar lo conservado, lo pendiente y
   una acción de recuperación. No perder el documento previo al abrir otro.
4. Una acción musical confirmada = una revisión válida. Un gesto continuo
   cuenta una vez. Navegar, enfocar, comparar o escuchar no crea revisiones
   musicales. Tras error sigue activa la última revisión válida. Una tarea
   se asocia a su entrada, revisión y destino; nunca atribuir su resultado a
   otro documento. C debe poder distinguir éxito y fallo sin leer la interfaz.

## A · Llegar con el aparato y salir con una copia

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC01 · DM · P0 · Diseño | Primera apertura; sin cable ni biblioteca | Elegir abrir archivo, localizar biblioteca o conectar. Abrir un proyecto en modo avión y llegar a su resumen. | Sin recientes, permisos o dispositivo: explicar cada ausencia por separado; poder seguir sin USB. |
| UC02 · DMC · P0 · Base | Elegir el aparato correcto entre varios | Enumerar pares sin transmitir; elegir puerto; consultar identidad, versión, perfil, mapa y capacidades sólo allí. Mostrar qué se puede hacer. | Puertos iguales, entrada sin salida, permiso denegado o sin respuesta: no adivinar; reconectar, conceder permiso o aislar una unidad y repetir. Una identificación corta no acredita versión. |
| UC03 · DMC · P0 · Base | Decidir si se puede guardar lo que acaba de tocar | Distinguir flash persistida de RAM. Con G1 en reposo, solicitar sesión; sólo continuar si se concede. | Ocupado: detener interpretación y esperar autoguardado; no forzar cierre de toma. Si no se conoce el estado de RAM, decirlo y no asegurar que se guardó lo último. Sin capacidad de lectura, UC08 o UC09. |
| UC04 · DMC · P0 · Base | Preservar y extraer en una operación | Elegir ubicación privada y nombres disponibles; descargar 1 MiB, verificar sesión, páginas, longitud y CRC; publicar ZIP, reabrir, comprobar huellas y convertir. Ver rutas y abrir proyecto desconectado. | Sin espacio, destino ocupado o permisos: elegir otro. Si sólo falla conversión o publicación del JSON, conservar ZIP y ofrecer UC12 desde él, sin nueva lectura. |
| UC05 · DMC · P0 · Base | Hacer sólo una copia o repetir en otra fecha | Elegir sólo copia; registrar instante, identidad declarada, perfil, mapa, tamaño y huella. Exigir igualdad binaria de dos lecturas independientes en reposo sin cambios, no de sus contenedores. | Imagen idéntica: conservar ambas ocasiones aunque compartan bytes. Diferencias: validación de estabilidad pendiente; preservar ambas y permitir comparar. |
| UC06 · DMC · P0 · Base | Interrumpir una descarga o perder el cable | Cancelar durante lectura; esperar fin o liberación por caducidad; comprobar que no queda copia válida parcial. Reintentar desde cero en sesión nueva. | Página incorrecta, CRC, tiempo agotado o desconexión: descartar parcial, explicar etapa; no continuar sobre otra unidad. Tras publicar ZIP, cancelar sólo conversión, conservar ZIP. |
| UC07 · DMC · P0 · Diseño | Cerrar o lanzar otra operación durante captura | Consultar progreso por etapa y bytes. Impedir segunda sesión sobre el puerto; al cerrar elegir esperar o cancelar con UC06. | Caída o suspensión: al volver reconciliar archivos ya publicados, revalidar, limpiar temporales propios huérfanos y no reanudar automáticamente. Otro proceso activo conserva sus temporales. |
| UC08 · DC · P0 · Base | Sólo H1 con exportación de bucle | Conservar `.syx` íntegro y verificar su trama; reconocerlo como **bucle parcial**. Consultar notas y, si se admite, oír preescucha genérica o exportar sólo ese bucle. | No atribuir STEP, arreglo, mezcla completa ni capacidad de restauración. Si falla CRC conservar como material no validado separado, no como copia usable. |
| UC46 · D · P0 · Diseño | Primera preservación con H1 sin G1 | Antes de modificar el único aparato, decidir qué toma persistida conservar. Si el acceso externo ya se validó en equipo de prueba, hacer fuera del Companion dos lecturas físicas independientes sin arranque intermedio, importar por UC09, cotejar bytes, verificar también en otro soporte. | RAM pendiente, acceso incierto, discrepancia o segundo soporte no verificado: detenerse; no forzar guardado, reinicio ni instalación. Explicar que UC08 no sustituye este procedimiento. |

## B · Entender, ordenar y recuperar sin instrumento

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC09 · DMC · P0 · Base | Importar BIN, BIN+JSON o ZIP de M‑Flasher | Elegir imagen y metadatos asociados; comprobar modelo, tamaño y suma si existe. Guardar paquete local con procedencia y estado de referencia. | BIN solo: «sin referencia externa». JSON discordante, ZIP ambiguo o tamaño erróneo: rechazar validación, conservar originales y permitir elegir el par correcto. |
| UC10 · DMC · P0 · Base | Comprobar una copia meses después | Releer manifiesto e imagen, verificar sumas y controles del perfil. Mostrar resultado fechado incluso si no hay interpretación musical. | Dañada o incompleta: marcarla, impedir uso como válida, localizar otra; no ocultar el resto de la colección. Sin referencia, indicar qué se puede comprobar desde su importación. |
| UC11 · DMC · P0 · Base | Averiguar qué contiene una imagen | Consultar perfil, procedencia de componentes y canción que seleccionaría H1. Distinguir válida, vacía, parcial, incompatible e indeterminada. | Estado ausente, perfil futuro o registro vigente desconocido: archivar íntegro; ofrecer sólo componentes reconocidos con carencias. No tomar sonidos de otra captura ni elegir una canción vieja como sustituto. |
| UC12 · DMC · P0 · Base | Extraer ahora o reintentar tras actualizar | Desde una imagen apta elegir proyecto autónomo o paquete de extracción. Abrir JSON en otra carpeta sin ZIP. Identificar mezcla y MIDI del modo activo frente a ficheros de LOOP bruto. | Extracción parcial sólo si se reconoce con certeza; indicar ausencias. Si falla el motor o la escritura, poder conservar el proyecto válido por separado. |
| UC13 · DMC · P0 · Base | Abrir proyecto ajeno, propio o antiguo | Validar esquema, tamaño, extensión H1 y compatibilidad del modelo. Mostrar revisión efectiva aunque falte la fuente; admitir proyecto anterior sin `bars` según perfil. | Versión nueva, extensión dañada o cambio no reproducible: preservar archivo, explicar límite y no renderizar el original en su lugar. |
| UC14 · DM · P1 · Diseño | Encontrar música entre muchas tomas | Elegir raíz local, crear colección, añadir y nombrar tomas y proyectos, buscar por texto, fecha, tipo y estado; ordenar y volver a abrir. | Nombres iguales: distinguir por fecha, colección e identificador. Fecha de captura desconocida no se sustituye por fecha de importación. Sin resultados: limpiar filtros. |
| UC15 · DM · P1 · Diseño | Mover biblioteca o retirar una entrada | Reindexar raíz, localizar archivo movido por huella y volver a vincular; quitar referencia de la colección y deshacer. | Huella distinta: tratar como otra versión. Quitar de colección nunca borra archivos ni rompe otras referencias. Carpeta ausente o de sólo lectura: poder abrir otra. |
| UC16 · D · P2 · Diseño | Comparar dos versiones deliberadamente guardadas | Seleccionar A y B; ver origen, fechas, tempo, duración, capas, notas, sonido y arreglo diferentes. Alternar escucha desde la misma posición y abrir la elegida. | Si B es más corta, indicar fin y volver al inicio; si alguna no se interpreta, comparar sólo metadatos disponibles. No fusionar ni cambiar proyecto activo al preescuchar. |
| UC17 · D · P2 · Diseño | Archivar varias imágenes a la vez | Seleccionar varias fuentes y una colección, revisar destinos, procesar cada una, listar guardadas, repetidas y fallidas; reintentar sólo fallidas. | Cancelar entre elementos o durante uno: conservar confirmados, separar pendientes y no confundir lote parcial con éxito total. |

## C · Escuchar y decidir qué cambiar

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC18 · DMC · P1 · Base | Reconocer la canción | Inspeccionar BPM, compás, modo, duración, capas e instrumentos, ajustes, partes, notas del patrón y ataques del arreglo por separado. Navegar sin editar. | Instrumento reservado: conservar código y señalar desconocido. Una capa sin notas no es una capa silenciada. Distinguir instrumento actual de capas numeradas. |
| UC19 · DMC · P1 · Base | Oír la revisión sin USB | Solicitar reproducción, identificar motor y versión, preparación, inicio, avance, detener y final. Repetir con otra canción sin colas previas. | Sin salida o motor, mostrar causa; mantener exportación compatible. No pasar en silencio a sonidos genéricos. Cancelar preparación no debe arrancar audio después. |
| UC20 · DM · P1 · Diseño | Revisar un pasaje sin volver a empezar | Pausar, buscar una parte o instante, reanudar, repetir un intervalo de escucha y salir de repetición. Ver cursor y parte correspondientes. | Al cambiar revisión detener e invalidar audio obsoleto; ajustar posición si acorta. La repetición de escucha no modifica SONG ni limita la exportación. |
| UC21 · D · P1 · Diseño | Entender por qué algo no suena | Inspeccionar una capa en una parte; contrastar pertenencia y audibilidad por modo, notas, Solo, SONG, silencio y volumen. Localizar control responsable. | Con capas desactivadas los controles por capa no se aplican. Sin notas activas, diferenciar patrón vacío, pasos ocultos, parte vacía y salida de audio fallida. |

## D · Editar la música, con una revisión por acción

Precondición común: proyecto compatible en escritorio; capa existente y habilitada
cuando proceda. Seleccionar una parte da contexto, no crea una copia independiente
del patrón. Validar de nuevo contra la revisión de origen al confirmar.

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC22 · DC · P1 · Base | Cambiar el pulso o el patrón que se oye | Ajustar tempo 40–240, swing 0–100; alternar LOOP/STEP deliberadamente. Ver longitud efectiva, compás y duración recalculada; volver conservando ambos patrones. | Advertir si patrón destino vacío; cancelar mantiene modo y sonido. No prometer que el swing recoloca eventos LOOP ya grabados. Compás y longitud LOOP son consulta. |
| UC23 · D · P1 · Diseño | Leer una interpretación densa | Elegir capa; ver alturas, tiempos, duración, velocidad, regla de compases y lista exacta. Ampliar, desplazar y localizar notas simultáneas. | Ataques coincidentes, solapados o que cruzan el final: conservar orden y eventos, distinguir duración desconocida de silencio; no inventar liberaciones. |
| UC24 · DC · P1 · Base | Corregir un fallo en LOOP | Añadir en un hueco o seleccionar nota inequívoca; cambiar altura 0–127, inicio, duración y velocidad 1–127; confirmar, oír y borrar. Ver ataques y liberaciones emparejados. | Inicio desde 0 a 96 ticks/negra; duración positiva, fin anterior al límite, máximo 2048 eventos. Impedir solape nuevo de igual altura en la capa, edición individual ambigua o reordenación no soportada. |
| UC25 · DC · P1 · Base | Transponer una capa | Seleccionar capa por ID y semitonos; comprobar modo y alcance, aplicar a todo el patrón activo, también a pasos ocultos. Oír las partes afectadas. | Una nota fuera de 0–127 invalida todo el cambio. Sin notas en el modo elegido, explicar y ofrecer inspeccionar el otro. |
| UC26 · DC · P1 · Base | Preparar un patrón rítmico STEP | Elegir 1/8, 1/16 o 1/32 y 1–128 compases en potencias de dos. Mostrar solicitados, efectivos, pasos activos y ocultos. | Reducir a compases completos que quepan en 64 pasos. Acortar no borra; ampliar recupera. A 1/32 swing sin efecto; verificar 7/8 y vuelta impar. |
| UC27 · DC · P1 · Base | Construir un acorde STEP | Elegir paso y una de ocho posiciones compartidas, capa o instrumento actual, altura y velocidad. Añadir, sustituir explícitamente o vaciar una posición. | Paso fuera de longitud, capa ausente o posición llena: explicar y elegir otra, sin sobrescribir al seleccionar. No confundir número visible desde 1 con índice JSON desde 0. |
| UC28 · DC · P1 · Base | Construir la estructura SONG | Activar SONG, inicializar una parte si no hay ninguna; duplicar, mover y quitar partes. Ver nuevo orden y duración; desactivar sin perder arreglo. | De 1 a 16 partes activas. No quitar la última ni crear una 17.ª. Duplicar copia pertenencias, no notas; una parte vacía conserva su duración. |
| UC29 · DC · P1 · Base | Variar la instrumentación de una parte | Seleccionar cruce capa/parte y cambiar pertenencia, contrastar antes/después, deshacer. | Capa no conocida por SONG suena en todas: al primer cambio conservar las demás. Solo no cambia la pertenencia almacenada. No fingir que una celda contiene un clip independiente. |
| UC30 · DC · P1 · Base | Mezclar y aislar capas | Ajustar volumen 0–100 y Solo de una o varias; quitar Solo y comparar silencio con SONG apagado. Ver qué ajustes se guardarán y exportarán. | Con capas habilitadas: Solo prevalece sobre SONG y SONG sobre silencio. Indicar cuándo un control conserva valor sin efecto y cómo recuperarlo. |
| UC31 · DC · P1 · Base | Cambiar el timbre como en el panel | Elegir instrumento y algoritmo por nombre, ajustar K1–K4 y oír. Reasignar el sonido en LOOP y STEP de esa capa manteniendo sus controles. | Dos capas con mismo timbre siguen independientes. No ofrecer posiciones reservadas; incluir LAVA 9 si procede. Mostrar alcance doble antes de cambiar. |
| UC32 · DC · P1 · Base | Perfilar ataque y modulación | Editar ADSR y LFO (forma, frecuencia, profundidad, destino) con valores y nombres del perfil; comparar revisión previa. | Parámetro no implementado o fuera de rango: explicar, no normalizar silenciosamente. Un ajuste de capa no cambia otro banco. |
| UC33 · DC · P1 · Base | Dar ambiente a la mezcla | Editar eco, división temporal, espacio y tono del banco de efectos activo. Escuchar mezcla antes/después. | Sin banco disponible dejar en consulta. Distinguir claramente FX global de timbre de capa; MIDI no transporta esta mezcla. |
| UC34 · D · P0 · Base | Experimentar sin perder la toma | Deshacer y rehacer, volver a una revisión anterior, editar desde ella y guardar versión con nombre. Reabrirla fuera de la sesión. | Al bifurcar conservar la rama anterior recuperable. Error de escritura, conflicto con otra ventana o revisión obsoleta: no aplicar al objetivo equivocado; reabrir o guardar aparte. |
| UC35 · DM · P0 · Diseño | Interrumpir el trabajo y volver | Distinguir borrador, revisión local ya persistida y copia con nombre. Al cambiar documento, cerrar o sufrir una caída, recuperar última revisión íntegra. | Con cambios sin confirmar, elegir aplicar, descartar o quedarse. Al reiniciar ofrecer recuperación sin reproducir ni transmitir; no anunciar guardado si falló el disco. |

## E · Entregar, compartir y mantener el control

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC36 · DMC · P1 · Base | Llevar notas a un DAW | Elegir revisión y MIDI del arreglo activo; revisar duración, ataques, tempo, compás, pistas y pérdidas. Abrir SMF tipo 1 en lector independiente y cotejar tiempos y velocidades. | Avisar de redondeos, colisiones de tecla, arpegiador, ausencia de timbres/FX y canales reutilizados tras 15 pistas. Sin representación segura, detener, no truncar. |
| UC37 · DMC · P1 · Base | Entregar la mezcla | Elegir WAV estéreo 44,1 kHz/24 bits. Mostrar motor H1, versión, duración, límites, sustituciones conocidas y tamaño previsto. Exportar sin tarjeta de sonido y reabrir. | Límite WAV, espacio, cancelación o motor incompatible: no publicar archivo incompleto ni sustituir por original. Comparar PCM con escucha de igual revisión. |
| UC38 · DM · P1 · Diseño | Compartir proyecto o resultado | Elegir JSON editable, MIDI o WAV y ver qué incluye. En móvil compartir sólo el archivo elegido mediante el sistema. | JSON incluye componentes y ajustes H1; no adjuntar ZIP privado. Cancelar o perder permiso de destino conserva original local. No afirmar recepción por terceros. |
| UC39 · DM · P1 · Diseño | Trabajar con teclado, lector o pantalla pequeña | Completar captura, apertura y entrega sin depender de color, precisión o arrastre; en D editar una nota por valores. Mantener contexto al cambiar tamaño, escala u orientación. | Con texto grande o sin puntero, disponer de lista equivalente, foco visible, mensajes anunciados y salida de diálogos sin cambios. |
| UC40 · M · P0 · Diseño | Continuar en el teléfono | Importar captura o proyecto compatible del escritorio, consultar y escuchar, guardar privado y compartir entrega. Contrastar la misma revisión con D. | Llamada, cambio de salida, bloqueo, permiso USB revocado o suspensión: pausar audio, detener transferencia insegura según UC07, recuperar documento al volver. Sin edición avanzada ni escritura. |
| UC41 · DMC · P2 · Diseño | Pedir ayuda tras un fallo | Consultar versión, motor, créditos, etapa y causa. Copiar diagnóstico revisable y acción siguiente. | Omitir rutas personales, nombres, bytes musicales y flash del diagnóstico por defecto. Sin red, ayuda y créditos siguen disponibles. |

## F · Simular hoy y delimitar la restauración futura

| ID · destino · prioridad · alcance | Necesidad y condiciones | Recorrido y resultado comprobable | Desvío y recuperación |
|---|---|---|---|
| UC42 · DC · P1 · Base | Saber qué cambiaría una restauración de datos | Elegir primero ZIP actual, luego ZIP anterior G1 0.1.0; verificar, comparar en RAM, ver antes/después, ajustes incluidos, sectores y bytes. Salir sin escritura. | Iguales: cero cambios. Diferencias protegidas, identidad de firmware o mapa incompatible: rechazar. G1 no distingue unidades idénticas. No hay paso de simulación a envío. |
| UC43 · D · P2 · Diseño | Evaluar cargar sólo una canción | Con un futuro adaptador local probado, elegir copia previa y proyecto; enumerar datos musicales sustituidos y ajustes ajenos preservados. Comparar selección tras arranque simulado. | Si no se puede aislar la canción, declarar «no simulable». Nunca convertir esta petición en reposición total. |
| UC44 · D · P0 · Reservado | Restaurar datos o cargar canción en hardware de prueba autorizado | Sólo tras P6 y soporte explícito: identificar unidad y estado persistido, verificar copia previa reciente, elegir alcance, simular, revisar sustituciones y confirmar destino exacto. | Sin recuperación persistente demostrada, perfil o identidad inequívoca, o ante RAM pendiente, cambios o desconexión, invalidar plan. Firmware comprueba permisos completos. Cancelable antes de modificar. |
| UC45 · D · P0 · Reservado | Saber si terminó una futura escritura | Releer, cotejar y comprobar arranque y autoguardado coherentes antes de anunciar éxito. | Corte, discrepancia o confirmación perdida: estado indeterminado, no repetir automáticamente; exigir recuperación probada y verificación. Nunca ofrecer desconectar o cancelar en fase irreversible. |

## Cobertura y pruebas de recorrido

| RF de SPEC | Casos que lo hacen observable |
|---|---|
| 01 / 02 / 03 / 04 | 02 / 04–05 / 03,07 / 04,06–07,10 |
| 05 / 06 / 07 / 08 | 05,14,46 / 08,46 / 11,18 / 11–12 |
| 09 / 10 / 11 | 18,21–33 / 14–17,34–35 / 11,13 |
| 12 / 13 / 14 / 15 | 42–44 / 42,44 / 04,42–44 / 45 |
| 16 / 17 / 18 / 19 | 08,19–20 / 36 / 37 / 09–10 |
| 20 / 21 / 22 / 23 | 19,37,41 / 01,39–40 / 04,12–13,38 / 19,22–38 |

Pruebas transversales, además de los desvíos de cada fila:

1. **Ensayo**: UC02→04→10→13→19 sin USB. Repetir cancelando y llenando el disco
   justo después del ZIP. La copia previa se sigue verificando. En validación
   de perfil contrastar además contra lectura física independiente.
2. **Tema de referencia**: 120 BPM, 4/4, 768 ticks, cinco capas, 10 partes,
   56 ataques LOOP frente a 329 en SONG y 40 s. UC23–24: capa 1, tick 48,
   nota 71, duración 20, velocidad 77 → ocho ataques adicionales en SMF.
   Deshacer → MIDI y PCM de referencia. Distinguir 46 notas editables y
   10 ataques ambiguos. Usar material local, no distribuir la captura.
3. **Patrón**: UC22→26→27→28→30→36; 7/8, rejilla 1/32, 128 compases
   pedidos → 56 pasos efectivos, dos compases. Ocultar y recuperar un acorde
   en el último paso. Probar dos capas homónimas y una posición sin capa.
4. **Archivo**: UC09→14→17→15→16 con BIN sin referencia, una copia dañada,
   dos tomas idénticas y proyecto sin fuente. Verificar que sus estados no
   se confunden ni un fallo impide recuperar los demás.
5. **Cambio de contexto**: UC34→35→40→38. Abrir la misma revisión en D y M,
   comparar modelo, duración y eventos; exigir equivalencia de audio según
   tolerancias de P5 antes de certificar plataforma. Interrumpir y reanudar.
6. **Fin incierto** (UC06–07): perder el acuse final incluso con el 100 %
   recibido invalida la transferencia. En unidad de prueba, tras cancelar,
   desconectar y dejar caducar por separado, comprobar nueva lectura y que
   un cambio posterior se autoguarda y sobrevive al reinicio.
7. **Privacidad** (UC04,12,38): con marcadores sintéticos distintos por
   región, inspeccionar JSON y adjuntos. Sólo modelo, procedencia y componentes
   musicales permitidos; ningún bloque de firmware, calibración, fábrica
   ni imagen. Revisar también el destino compartido, si es legible.
8. **Sonido** (UC19,37): comparar PCM posganancia con banco C independiente
   en A→B→A, incluyendo B fallida y cancelada. Ambas A idénticas en la misma
   plataforma. Avisar MASTER al máximo sujeto al límite H1, sin emular altavoz
   ni añadir cola tras la última vuelta.
9. **Ritmo y máscaras** (UC21,26–30,36): 7/8, un compás, 1/8, swing 100:
   siete pasos, 64,32 y 31,68 ticks alternos, cada vuelta empieza larga;
   dos vueltas = 704,64 ticks → 705 en MIDI. Partir de un LOOP sintético
   con una nota sin capa de altura distinta y crear otra así en STEP:
   sigue disparándose en audio y MIDI con Solo
   ajeno, SONG vacío de capas en esa parte y silencio de pistas. Sin capas
   habilitadas no se filtran ataques por máscara y el motor usa el instrumento
   actual; no atribuir timbre H1 al MIDI. Probar sin arpegiador ni FX.
10. **Índice perdido** (UC14–15,34–35): eliminar o corromper sólo el índice
    en una copia de ensayo. Reconstruir desde archivos y registros persistentes
    de tomas y ramas, recuperar dos ocasiones con la misma huella, sus fechas,
    procedencia y ediciones. Si faltan registros antiguos, señalar desconocidos;
    no inventar tomas a partir del ZIP deduplicado.
