# FM‑1 Companion · Casos de uso en teléfono y tableta

Quiero guardar lo que acabo de tocar antes de empezar otra canción. De camino
a casa, sin cable ni cobertura, quiero corregir una nota, probar otro arreglo
y enviar la mezcla sin entregar la memoria del instrumento.

## Alcance y punto de partida

Contrato de aceptación propuesto sobre `6756c52`. Cada fila indica qué hacer,
qué observar y qué repetir si algo falla. Los enlaces UC remiten a
[USE-CASES](USE-CASES.md); las letras de pantalla, a [UI](UI.md); U y P, al
[PLAN](PLAN.md). **Preservación y recuperación tienen prioridad sobre edición
y entrega.** Un caso descrito no equivale a una función disponible.

* **Prototipo**: [Biblioteca](../mobile/lib/library.dart) importa un fichero
  BIN, ZIP o JSON por selección (hasta 4 MiB), no un par BIN+JSON. La
  [ABI v1](ABI.md) ofrece información, proyecto y MIDI. En [Escucha](../mobile/lib/main.dart)
  se consulta la ficha; no hay audio, WAV, editor ni USB. El
  [registro de sesión](../mobile/lib/session.dart) guarda etapa, toma y huella,
  no un historial de revisiones. El selector de salida no acredita la escritura.
* **Evidencia parcial**: [Android](ANDROID.md) documenta en emulador Android
  15 x86_64 partes de M01–02, M05, M11, M27–29 y M31. ARM64 empaquetado,
  iOS, dispositivos físicos y proveedores remotos pendientes de ensayo.
* **Objetivo móvil**: Biblioteca, Dispositivo y Escucha según UI M y UC40.
  **M13 y M15–M26 amplían ese alcance** con diagnóstico y edición completa
  local, incluidos en escritorio pero excluidos de la primera interfaz móvil.
  Se entra por «Editar» desde Escucha; no hace falta un PC. Las operaciones
  de [proyecto](../src/project.rs) son referencia musical, no una API de
  edición ya disponible en Flutter. Ninguna fase móvil permite escribir,
  instalar firmware ni restaurar en el FM‑1.

**Reglas comunes.** Copia = imagen privada inmutable y manifiesto; toma =
ocasión de guardado; proyecto = canción autónoma; revisión = cambio local
confirmado; entrega = fichero elegido para salir. Toda tarea identifica toma,
revisión y destino. Validar en temporal privado antes de publicar con nombre
nuevo; nunca sustituir implícitamente. Si falla, indicar en pantalla y al
lector qué ocurrió, qué se conserva y cómo seguir. Abrir otro documento no
destruye el anterior. Sólo una acción explícita en Dispositivo inicia tráfico
USB‑MIDI; ni editar ni reproducir envían notas al aparato.

## Preservar sin conexión · UI M/B/I · U2–3, U5 · P1–4, P7

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M01 · UC01,40–41 | Instalar, activar modo avión, arrancar sin cable ni cuenta. Ir de Escucha vacía a Biblioteca, abrir ayuda y créditos. | Importar localmente sin permisos USB ni acceso general al disco. Si el documento sólo está en la nube, elegir otro. Llegar hasta la entrega local sin tráfico de red de la app. Excluir datos privados de Android Auto Backup y de la migración automática entre dispositivos; comprobar ambos por separado en M10 y M32. |
| M02 · UC09,13 | Desde Archivos elegir BIN, ZIP o proyecto; volver a la app antes y después de que llegue el resultado del selector. Retirar acceso al original y reiniciar. | Una selección produce una sola toma privada, reabierta tras validar en primer plano. BIN solo: «sin referencia». Cancelar, cortar el flujo o superar 4 MiB en el prototipo no deja una toma parcial ni desplaza la selección anterior. |
| M03 · UC09–11 | Elegir expresamente BIN y metadatos de M‑Flasher, o su ZIP. Revisar modelo, longitud, sumas, procedencia y fecha de verificación. Repetir meses después. | Distinguir referencia externa de huella local. Par discordante, ZIP ambiguo o alteración posterior: no usar como válido. Imagen íntegra de perfil desconocido: archivar sin afirmar que hay canción interpretable. |
| M04 · UC11–13 | Extraer sin aparato. Abrir el JSON en otro teléfono sin ZIP. Repetir con proyecto antiguo sin `bars` y comparar longitud efectiva y eventos con escritorio según el perfil compatible. | No modificar el fichero antiguo. Señalar componentes ausentes, vacíos o desconocidos. No rescatar otro registro del anillo ni mezclar tomas. Versión futura o edición no reproducible: conservar fichero y explicar incompatibilidad, sin reproducir otra versión. |
| M05 · UC05,14–15 | En el APK anterior importar dos veces los mismos bytes y otra toma homónima. Actualizar con la misma firma sin desinstalar ni borrar datos. Buscar, filtrar, quitar de colección y deshacer; reconstruir el índice según M31. | Recuperar tres ocasiones distintas con sus referencias y metadatos registrados. No deducir origen ni fecha de captura del nombre, fecha de importación o actualización. Quitar no borra; al volver a vincular, huella distinta implica otra versión. |
| M06 · UC02–03,08,46 | Conectar por adaptador USB y abrir Dispositivo. Enumerar sin transmitir. Probar alimentación insuficiente, anfitrión no disponible, dos pares homónimos, par incompleto y puerto ocupado. | Con MIDI del sistema elegir un par USB de entrada/salida disponible; no exigir permiso de acceso USB directo. Con USB Host directo comprobar permiso por dispositivo, pedirlo sólo si falta y respetar la denegación. No combinar puertos ni cambiar de vía automáticamente. Aislar la unidad o liberar el puerto y repetir. |
| M07 · UC03–05,46 | Consultar identidad, versión, perfil, mapa y capacidades sólo en el par elegido. Con G1 elegir «Sólo copia» o «Copia + proyecto». Ver espacio, dirección FM‑1 → móvil, etapa y bytes. | Sin G1 compatible, importar o consultar la guía externa de primera copia; un bucle H1 parcial no basta. Si G1 está ocupado, esperar autoguardado. Exigir sesión concedida; sólo flash persistida, no RAM. Verificar páginas, CRC, 1 MiB y cierre confirmado; publicar ZIP, reabrir y cotejar huellas antes de convertir. Si falta espacio para JSON, reintentar desde ZIP sin cable. |
| M08 · UC05–07 | Hacer dos lecturas independientes en reposo. Durante otra, pulsar dos veces Descargar, navegar y solicitar cierre voluntario. Probar «Esperar» y «Cancelar» por separado, luego CRC erróneo y pérdida del acuse final. | Comparar imágenes, no ZIP; conservar ambas ocasiones y señalar discrepancia. Una sola sesión. Esperar mantiene la tarea visible hasta terminar. Cancelar exige liberación o caducidad antes de repetir desde cero. Sin acuse, ni al 100 % hay copia válida. Cancelar después de publicar conserva el ZIP. |
| M09 · UC06–07,40 | Durante lectura retirar cable, revocar permiso, bloquear pantalla, suspender o terminar el proceso, por separado. Conectar otra unidad del mismo modelo. | Invalidar sesión; al volver revalidar lo publicado, retirar sólo temporales propios abandonados y explicar la etapa. Sin continuación automática: volver a elegir par, comprobar acceso según M06 y abrir sesión nueva. Un permiso aún vigente evita el diálogo, no la selección. La huella no identifica la unidad. |
| M10 · UC04,10,35 | Antes de cambiar de teléfono, guardar expresamente una segunda copia privada en otro soporte. Ensayar restauración de Android Auto Backup y transferencia automática entre teléfonos antes de reimportar manualmente. | En ambos destinos la biblioteca debe estar vacía (M32). Advertir que desinstalar puede perderla. Separar «Guardar copia privada» de compartir música; avisar del contenido de flash. Verificar manifiesto e imagen del segundo soporte al reimportar. Si no puede releerse, indicar «sin verificar» y conservar la primera. |

## Escuchar y entender · UI M/T/A · U4–5 · P5, P7

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M11 · UC18,40 | Abrir una toma y recorrer resumen → parte → capa. Volver a la lista. | Ver revisión, modo, BPM, compás, duración, capas numeradas, instrumentos, partes, notas del patrón y ataques del arreglo por separado. Dos timbres iguales siguen distinguibles. Código reservado visible como desconocido. Navegar no edita. |
| M12 · UC19–20 | Preparar audio H1, reproducir, pausar, buscar por parte o tiempo, repetir un intervalo, salir y detener desde el minirreproductor. | Mostrar motor, versión, posición y parte. La repetición no cambia SONG ni recorta la entrega. Cancelar mientras prepara impide arranque tardío. Sin salida o motor, explicar causa y mantener entregas compatibles, sin sustitución sonora. |
| M13 · UC18,21,30 | Tocar «¿Por qué no suena?» en una capa y parte concretas. | Mostrar notas activas, pasos ocultos, pertenencia, Solo, silencio, volumen y estado de salida; enlazar al ajuste responsable. Distinguir capa vacía, parte vacía y fallo de audio. Con capas desactivadas explicar que no se filtra por sus máscaras. |
| M14 · UC19–20,40 | Recibir llamada, perder foco, quitar auriculares, cambiar Bluetooth por altavoz o bloquear durante preparación y reproducción. | Al detectar la interrupción o cambio de ruta, pausar y dejar de alimentar la salida. Medir por equipo el tiempo entre aviso y silencio y el audio residual en la nueva ruta; el sistema puede haber enviado muestras antes del aviso. Recuperar documento y posición; sólo reanudar por orden explícita. Si cambió la revisión, desechar audio anterior y ajustar posición. |

## Editar la canción entera · ampliación de UI M con N/A/S/T · U4–5 · P4–5, P7

Partir de proyecto compatible. Mostrar en cada hoja revisión, patrón, capa
por número y parte cuando corresponda. Una parte SONG selecciona capas para
una vuelta; **cambiar el patrón cambia todas sus apariciones**. Mostrar el
alcance antes de aceptar. Cada confirmación válida crea una revisión; un
gesto continuo cuenta una vez. Cancelar, enfocar o desplazar no crea ninguna.
Revalidar el objetivo al confirmar y al reabrir en escritorio.

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M15 · UC22 | Introducir tempo 40–240 y swing 0–100; alternar LOOP y STEP. | Recalcular duración, conservar ambos patrones. Avisar si el destino está vacío y permitir cancelar. Compás y longitud LOOP son de consulta; el swing no reescribe los tiempos LOOP. Rechazar 241 BPM. |
| M16 · UC23,39 | Ampliar una zona densa con dos dedos o botones; desplazar con uno. Seleccionar por lista dos ataques coincidentes. | Regla y lista coinciden en capa, altura, inicio, duración y velocidad. Conservar orden, cruces del final y liberaciones desconocidas. Si un dedo se levanta antes que el otro no insertar ni mover notas. |
| M17 · UC24 | En LOOP añadir, mover, ajustar por valores y borrar una nota inequívoca. Ver ataque y liberación a 96 ticks por negra. | Altura 0–127, velocidad 1–127, inicio ≥ 0, duración positiva y fin anterior al límite. Rechazar solape nuevo de igual altura en la capa, par ambiguo, reordenación no admitida o superar 2048 eventos; ningún cambio parcial. |
| M18 · UC25 | Elegir capa y semitonos; revisar el alcance y transponer el patrón activo. | Incluir pasos ocultos, respetar el otro patrón y las demás capas. Si una sola altura sale de 0–127, rechazar todo. Sin notas, ofrecer consultar el otro patrón. |
| M19 · UC26 | En STEP elegir 1/8, 1/16 o 1/32 y de 1 a 128 compases en potencias de dos. Acortar y ampliar. | Ver pedido y efectivo, compases completos hasta 64 pasos, activos y ocultos. Recuperar al ampliar. En 7/8 a 1/32 con 128 pedidos quedan dos compases y 56 pasos; swing sin efecto. |
| M20 · UC27 | Tocar un paso, elegir una de ocho posiciones compartidas, capa o instrumento actual, altura y velocidad. Completar acorde, sustituir y vaciar. | Paso 1 corresponde al índice 0. Seleccionar no sobrescribe; pedir sustitución explícita. Con ocho ocupadas, capa inexistente o paso oculto, explicar el límite y conservar el acorde. |
| M21 · UC28–29 | Activar SONG sin partes, duplicar, mover con botones, cambiar una celda capa/parte y quitar una parte. Desactivar y reactivar. | Inicializar una vuelta; mantener 1–16 partes activas. Duplicar copia pertenencias, no notas. Una parte vacía dura una vuelta. Para capa antes desconocida conservar inclusión en las demás. Rechazar quitar la última o crear la 17.ª. |
| M22 · UC21,30 | Ajustar volumen 0–100, silencio y Solo de varias capas. Comparar con SONG activo e inactivo. | Con capas habilitadas, Solo prevalece sobre SONG y SONG sobre silencio. Mostrar valor guardado aunque no actúe. Solo no modifica pertenencias. Un ataque sin capa no desaparece por esas máscaras. |
| M23 · UC31 | Elegir instrumento y algoritmo por nombre, ajustar K1–K4 y escuchar la capa. | Advertir que la reasignación afecta LOOP y STEP. Conservar controles al reasignar, no cambiar otra capa homónima. Ofrecer LAVA 9 si procede y excluir posiciones reservadas. |
| M24 · UC32–33 | Editar envolvente ADSR y LFO (forma, frecuencia, profundidad, destino). Después cambiar eco, división, espacio y tono en FX. | Distinguir timbre de capa y efectos del banco activo de la mezcla. Ver nombres y rangos del perfil. Sin banco, sólo consulta. Rechazar valor no admitido sin normalizarlo ni modificar otros bancos. |
| M25 · UC34–35 | Deshacer, rehacer, volver a r1, crear otra rama y guardar con nombre. Si el APK anterior admite ramas, crearlas antes de actualizar según M05; si no, crearlas después. Repetir M31. | Recuperar ambas ramas, nombres, relaciones y contenido desde registros persistentes, sin inventar historial anterior. Copia intacta. Si otra vista cambió la revisión, recargar o guardar aparte. Al fallar el disco no anunciar guardado ni perder la última revisión íntegra. |
| M26 · UC34–35,40 | Con teclado en pantalla y cambio pendiente, pulsar Atrás, cambiar de documento, girar y matar el proceso en ensayos separados. | Al salir voluntariamente ofrecer aplicar, descartar o quedarse. Girar conserva borrador y foco sin confirmar. Tras caída recuperar última revisión persistida, distinguir borrador recuperable de versión con nombre; no arrancar audio ni USB. |

## Entregar y mantener el control · UI E/M y Acceso · U4–5 · P5, P7

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M27 · UC12–13,38 | Elegir «Proyecto editable» y abrir el JSON en escritorio sin imagen. Repetir con JSON ajeno con campos adicionales anidados que la ABI v1 conserva. | Generar la salida desde una lista cerrada de campos y componentes musicales permitidos, incluida sólo la procedencia prevista, o bloquear antes del selector si no se garantiza. Revalidar revisión efectiva, patrones, ajustes H1 y arreglo. Probar M32; no basta con advertir ni pedir confirmación. |
| M28 · UC36 | Exportar MIDI del arreglo activo y abrir con lector independiente. | SMF tipo 1, 96 PPQ; cotejar tempo, compás, pistas, ataques, velocidades y tiempos. Avisar de redondeos, colisiones, arpegiador, canales reutilizados tras 15 pistas musicales y ausencia de timbres/FX H1. No truncar si no cabe. |
| M29 · UC35,38,40 | Abrir el selector de salida de Android (SAF). Cancelar antes y durante la copia, revocar acceso, agotar espacio y terminar el proceso con selector abierto, por separado. | Sólo se garantiza publicación íntegra en privado. Conservar fuente y resultado privado validado. SAF puede dejar un fichero vacío o parcial: retirar sólo el recién creado por esta tarea si hay permiso y certeza; si no, avisar de destino incierto y pedir comprobación. Distinguir cancelación previa, entrega sin verificar y verificación por relectura. No reenviar ni sobrescribir homónimos. |
| M30 · UC19,37 | Sin salida de sonido, elegir WAV y revisar motor, versión, duración, tamaño previsto, espacio, límites y sustituciones conocidas. Renderizar, reabrir y comparar con escucha. | Estéreo 44,1 kHz/24 bits, misma revisión, MASTER al máximo sujeto al límite H1, sin emular altavoz ni añadir cola. Cancelación, falta de espacio o límite WAV: ningún parcial publicado en privado ni sustitución por revisión previa. Si ya empezó la copia externa aplicar limpieza y aviso de incertidumbre de M29. |
| M31 · UC07,15,34–35,40 | Tras actualizar sin borrar (M05), eliminar o dañar sólo el índice en una copia de ensayo. Aparte, interrumpir importación, validación o exportación; reiniciar con sesión dañada, toma ausente o huella cambiada. | Reconstruir tomas y ramas de M05/M25 desde ficheros y registros persistentes. Si faltan registros, señalar lagunas; un ZIP deduplicado no prueba cuántas tomas hubo ni su procedencia. Revalidar entradas privadas enumeradas, ignorar rutas de sesión y parciales. Informar de etapa conocida, mantener acceso a otras tomas y descartar resultados tardíos ajenos. |
| M32 · UC38,41 | Compartir un solo JSON, MIDI o WAV con una aplicación de prueba. Inyectar marcadores sintéticos distintos de fábrica, calibración, firmware e imagen en el JSON ajeno de M27. Cancelar y repetir. Consultar diagnóstico sin red. | Aplicar la lista cerrada de M27 o bloquear. Inspeccionar fichero guardado y adjunto recibido: cero marcadores, sólo el fichero elegido con permiso de lectura acotado, sin ZIP ni vecinos. No afirmar recepción. Diagnóstico revisable con versión, motor, etapa, causa y remedio; sin nombres, rutas, música ni flash. Comprobar también las salidas automáticas descritas abajo. |
| M33 · UC39–40 | Usar una mano en 360×800, rotar, dividir pantalla y pasar a tableta 840×600. Abrir teclado sobre el último campo y volver al detalle. | Objetivos táctiles ≥ 48 unidades lógicas en ambos ejes. Acciones alcanzables sobre teclado y áreas seguras. Conservar búsqueda, selección, cursor y tarea al pasar de lista apilada a paneles contiguos. Atrás cierra una sola capa de interfaz. |
| M34 · UC24,27,39 | Con TalkBack o VoiceOver y luego teclado externo, importar, corregir una nota por valores, crear acorde, mover parte y exportar sin arrastrar. | Anunciar capa, parte/paso, valor, estado y motivo de bloqueo. Foco visible y devuelto al origen; Escape cancela. Anunciar etapas y errores, no cada tick. Sin atajos detrás de diálogos ni durante escritura. Repetir captura con lector. |
| M35 · UC39 | Repetir M33–34 con texto al 200 %, alto contraste, movimiento reducido y sin distinguir colores. | Contraste mínimo 4,5:1 en texto normal y 3:1 en controles. Selección, silencio, progreso y error distinguibles por texto o forma. Sin recortes que impidan leer, cancelar o confirmar; toda rejilla dispone de lista y botones equivalentes. |

## Recorridos de aceptación y evidencia

Registrar por recorrido plataforma, dispositivo, versión de app, ABI y motor,
entrada sintética o referencia privada, revisión, resultado esperado y observado,
incluido el desvío. Marcar **pendiente** lo no ejecutado. No distribuir capturas
privadas. Las referencias RF corresponden a [SPEC](SPEC.md).

| Recorrido · RF | Casos y criterio de salida |
|---|---|
| Sin red · 07–11,19,21–22 | M01–05 → M11 → M27–29 → M31. Repetir el [ensayo Android](ANDROID.md) con `prueba.bin`: LOOP, 120 BPM, 4/4, 0,50 s, un ataque, dos pistas. Para esa versión comparar byte a byte con Linux: MIDI 71 bytes, JSON 59 517. Tras cierre forzado en selector, aviso de incertidumbre y cero reenvíos. |
| Preservación física · 01–06,14,19 | M06–10 → M04. Antes de habilitar captura por plataforma, repetir P3 en unidad de prueba, cotejar con lectura independiente y verificar tras cancelación, caducidad y desconexión que una nueva lectura funciona y el autoguardado posterior sobrevive al reinicio. |
| Ensayo sintético · 09–11,16–18,23 | M11–26 → M27–30. Generar `Bruma.json` con [mobile_demo.py](../tools/mobile_demo.py): cinco capas, ocho partes, 40 notas LOOP y 28 entradas STEP. Contrastar ambos modos con sus propias referencias MIDI y WAV. |
| Referencia privada · 09–11,16–18,23 | Sólo con autorización y en local, repetir la prueba 2 de UC: 56 ataques LOOP (46 notas editables y 10 ataques ambiguos), 329 en SONG, 40 s. M16–17: añadir en capa 1, tick 48, altura 71, duración 20, velocidad 77 → 337 ataques MIDI. M23, M28–30: cambiar timbre y cotejar PCM editado con banco C. Deshacer ambos cambios: MIDI y PCM de referencia. Sin acceso, marcar pendiente; Bruma no sustituye esta prueba. |
| Ritmo y tacto · 09,17,21,23 | M15–16 → M19–22 → M33–35. Ocultar y recuperar acorde del paso 56. En 7/8 a 1/8, un compás, swing 100, dos vueltas: 704,64 ticks → 705 MIDI. Repetir por lista sin gestos; misma música y cero revisiones accidentales. |
| Continuidad y privacidad · 16,18,20–23 | M12–14 → M25–32. Repetir A→B→A con B fallida y cancelada: ambas A idénticas en la misma plataforma; fijar tolerancias P5 antes de comparar plataformas. Inspeccionar adjuntos con marcadores sintéticos por región: cero datos protegidos. |

**Privacidad del almacenamiento (M01, M10, M32).** Revisar el manifiesto y
las reglas efectivas del APK instalado. `allowBackup="false"` por sí solo no
demuestra que el fabricante excluya la transferencia directa. Sembrar marcadores
distintos en tomas, revisiones, índice, sesión y temporales de entrega. Con
datos de prueba y los servicios del sistema habilitados, ensayar por separado
Auto Backup con restauración y migración directa entre dispositivos. Comprobar
que cada mecanismo se ejecutó con un dato de control permitido de otra app.
Inspeccionar el destino privado, no sólo la lista visible: ningún marcador.
Registrar versión y fabricante; sin prueba efectiva, exclusión pendiente.
Esto no sustituye la actualización local sin borrado de M05, que sí conserva datos.

Para cerrar U5 repetir los 100 ciclos de ABI por plataforma y los recorridos
aplicables en equipos físicos, incluido el mínimo Android anunciado. Separar
resultados de emulador, teléfono y tableta. Con músicos nuevos, pedir preservar,
encontrar una capa muda, corregir una nota y entregar la mezcla sin instrucciones.
Registrar ayudas, errores de destino y si distinguen copia, revisión y entrega.
Cualquier pérdida o envío involuntario impide aceptar el recorrido.
