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
| M01 · UC01,40–41 | Instalar, activar modo avión, arrancar sin cable ni cuenta. Ir de Escucha vacía a Biblioteca, abrir ayuda y créditos. | Se puede importar desde almacenamiento local sin permisos USB ni acceso general al disco. Un documento sólo en la nube se indica como no disponible; elegir otro. Repetir hasta la entrega local sin tráfico de red de la app. |
| M02 · UC09,13 | Desde Archivos elegir BIN, ZIP o proyecto; volver a la app antes y después de que llegue el resultado del selector. Retirar acceso al original y reiniciar. | Una selección produce una sola toma privada, reabierta tras validar en primer plano. BIN solo: «sin referencia». Cancelar, cortar el flujo o superar 4 MiB en el prototipo no deja una toma parcial ni desplaza la selección anterior. |
| M03 · UC09–11 | Elegir expresamente BIN y metadatos de M‑Flasher, o su ZIP. Revisar modelo, longitud, sumas, procedencia y fecha de verificación. Repetir meses después. | Distinguir referencia externa de huella local. Par discordante, ZIP ambiguo o alteración posterior: no usar como válido. Imagen íntegra de perfil desconocido: archivar sin afirmar que hay canción interpretable. |
| M04 · UC11–13 | Extraer el proyecto de la copia sin aparato. Abrir el JSON en otro teléfono sin su ZIP y contrastar la canción vigente. | Señalar componentes ausentes, vacíos o desconocidos. No rescatar otro registro del anillo ni mezclar tomas. Versión futura o edición no reproducible: conservar fichero y explicar incompatibilidad, sin tocar el original en su lugar. |
| M05 · UC05,14–15 | Importar dos veces los mismos bytes y otra toma homónima. Nombrar, buscar, filtrar, quitar de colección y deshacer; reconstruir el índice. | Recuperar las tres ocasiones por ID, origen y fecha, aun si comparten contenido. Fecha de captura desconocida sigue desconocida. Quitar no borra; al volver a vincular, huella distinta implica otra versión. |
| M06 · UC02–03,08,46 | Conectar por adaptador USB y abrir Dispositivo. Probar sin alimentación suficiente, sin soporte de anfitrión, con permiso denegado y con dos pares de igual nombre. | Enumerar sin transmitir; pedir acceso sólo al elegido, consultar identidad, versión, perfil, mapa y capacidades sólo allí. Si hay duda, aislar y repetir. Sin G1 compatible ofrecer importar o consultar la guía externa de primera copia; un bucle H1 parcial no la sustituye. |
| M07 · UC03–05 | Con G1 en reposo elegir «Sólo copia» o «Copia + proyecto». Ver espacio, dirección FM‑1 → móvil, sesión concedida, etapa y bytes. | Ocupado: esperar autoguardado, no forzarlo. Sólo se lee flash persistida; no garantizar RAM. Verificar páginas, CRC, 1 MiB y cierre confirmado; publicar ZIP, reabrir y cotejar huellas antes de convertir. Si falta espacio para JSON, reintentar desde ZIP sin cable. |
| M08 · UC05–07 | Hacer dos lecturas independientes en reposo. Durante otra, pulsar dos veces Descargar, navegar, volver y cancelar. Repetir con CRC erróneo y sin acuse final. | Comparar imágenes, no ZIP; conservar ambas ocasiones y señalar discrepancia. Una sola sesión. Ni siquiera al 100 % sin acuse hay copia nueva válida. Esperar liberación o caducidad; empezar de cero. Cancelar después de publicar conserva el ZIP. |
| M09 · UC06–07,40 | Durante lectura retirar cable, revocar permiso, bloquear pantalla, suspender o terminar el proceso, por separado. Conectar otra unidad del mismo modelo. | Invalidar sesión; al volver revalidar lo publicado, retirar sólo temporales propios abandonados y explicar la etapa. Ninguna continuación automática: volver a elegir puerto, obtener permiso y abrir sesión nueva. La huella no identifica la unidad. |
| M10 · UC04,10,35 | Antes de borrar datos de la app o cambiar de teléfono, guardar deliberadamente una segunda copia privada fuera de la biblioteca y reimportarla en instalación limpia. | Advertir que desinstalar puede perder la biblioteca. Separar «Guardar copia privada» de compartir música; avisar del contenido de flash. Verificar manifiesto e imagen en el segundo soporte. Si no puede releerse, indicar «sin verificar» y conservar la primera. |

## Escuchar y entender · UI M/T/A · U4–5 · P5, P7

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M11 · UC18,40 | Abrir una toma y recorrer resumen → parte → capa. Volver a la lista. | Ver revisión, modo, BPM, compás, duración, capas numeradas, instrumentos, partes, notas del patrón y ataques del arreglo por separado. Dos timbres iguales siguen distinguibles. Código reservado visible como desconocido. Navegar no edita. |
| M12 · UC19–20 | Preparar audio H1, reproducir, pausar, buscar por parte o tiempo, repetir un intervalo, salir y detener desde el minirreproductor. | Mostrar motor, versión, posición y parte. La repetición no cambia SONG ni recorta la entrega. Cancelar mientras prepara impide arranque tardío. Sin salida o motor, explicar causa y mantener entregas compatibles, sin sustitución sonora. |
| M13 · UC18,21,30 | Tocar «¿Por qué no suena?» en una capa y parte concretas. | Mostrar notas activas, pasos ocultos, pertenencia, Solo, silencio, volumen y estado de salida; enlazar al ajuste responsable. Distinguir capa vacía, parte vacía y fallo de audio. Con capas desactivadas explicar que no se filtra por sus máscaras. |
| M14 · UC19–20,40 | Recibir llamada, perder foco, quitar auriculares, cambiar Bluetooth por altavoz o bloquear durante preparación y reproducción. | Pausar sin fuga al altavoz. Recuperar documento y posición; sólo reproducir por orden explícita. Si cambió la revisión, desechar audio anterior y ajustar posición a la nueva duración. Probar también regreso con otra canción abierta. |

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
| M25 · UC34–35 | Deshacer, rehacer, volver a r1, crear otra rama y guardar con nombre. Reabrir ambas tras reiniciar. | Ambas ramas recuperables y copia intacta. Si otra vista cambió la revisión, impedir confirmar sobre ella; recargar o guardar aparte. Al fallar el disco no anunciar guardado ni perder la última revisión íntegra. |
| M26 · UC34–35,40 | Con teclado en pantalla y cambio pendiente, pulsar Atrás, cambiar de documento, girar y matar el proceso en ensayos separados. | Al salir voluntariamente ofrecer aplicar, descartar o quedarse. Girar conserva borrador y foco sin confirmar. Tras caída recuperar última revisión persistida, distinguir borrador recuperable de versión con nombre; no arrancar audio ni USB. |

## Entregar y mantener el control · UI E/M y Acceso · U4–5 · P5, P7

| ID · origen | Situación y acción | Aceptación y prueba de fallo |
|---|---|---|
| M27 · UC12–13,38 | Elegir «Proyecto editable», revisar contenido y guardar JSON en Archivos. Abrir en escritorio sin imagen. | Coinciden revisión efectiva, ambos patrones, ajustes H1 y arreglo. No incluir firmware, calibración ni imagen. Probar JSON ajeno con campos extra: la ABI v1 los conserva; no declarar segura la entrega sin revisar su contenido o bloquearla explicando el motivo. |
| M28 · UC36 | Exportar MIDI del arreglo activo y abrir con lector independiente. | SMF tipo 1, 96 PPQ; cotejar tempo, compás, pistas, ataques, velocidades y tiempos. Avisar de redondeos, colisiones, arpegiador, canales reutilizados tras 15 pistas musicales y ausencia de timbres/FX H1. No truncar si no cabe. |
| M29 · UC35,38,40 | Abrir selector de salida. Cancelar, revocar acceso, agotar espacio y terminar el proceso con selector abierto, por separado. | Conservar fuente privada. Distinguir cancelado, entregado al selector sin verificar, verificado por relectura y destino incierto tras caída. No reenviar al volver ni sobrescribir homónimos. Si el proveedor no garantiza publicación indivisible, conservar resultado local comprobable. |
| M30 · UC19,37 | Sin salida de sonido, elegir mezcla WAV, revisar motor, versión, límites, duración y espacio. Renderizar, reabrir y comparar con escucha. | Estéreo 44,1 kHz/24 bits, misma revisión y ganancia H1, sin cola añadida. Cancelación tardía, falta de espacio o límite WAV: no publicar parcial ni sustituir por una revisión previa. |
| M31 · UC07,35,40 | Interrumpir importación, validación o exportación; reiniciar con sesión dañada, toma ausente o huella cambiada. | Informar de la etapa si se conoce. Revalidar desde entradas privadas enumeradas; nunca confiar en una ruta del registro ni en una validación anterior. Ignorar parciales. Mantener acceso a las otras tomas; ningún resultado tardío cambia de documento. |
| M32 · UC38,41 | Compartir por la hoja del sistema un solo JSON, MIDI o WAV con una aplicación de prueba. Cancelar y repetir. Consultar diagnóstico sin red. | Sólo el adjunto elegido y permiso de lectura acotado; sin ZIP, vecinos ni rutas internas. No afirmar recepción. Previsualizar diagnóstico con versión, motor, etapa, causa y remedio; sin nombres, rutas, música ni flash. |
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
| Ensayo musical · 09–11,16–18,23 | M11–18 → M21–26 → M27–30. Referencia privada de UC, prueba 2: 56 ataques LOOP, 329 en SONG, 40 s. Añadir capa 1, tick 48, altura 71, duración 20, velocidad 77: 337 ataques en MIDI. Cambiar timbre y cotejar PCM editado con banco C. Deshacer ambos cambios: MIDI y PCM de referencia. |
| Ritmo y tacto · 09,17,21,23 | M15–16 → M19–22 → M33–35. Ocultar y recuperar acorde del paso 56. En 7/8 a 1/8, un compás, swing 100, dos vueltas: 704,64 ticks → 705 MIDI. Repetir por lista sin gestos; misma música y cero revisiones accidentales. |
| Continuidad y privacidad · 16,18,20–23 | M12–14 → M25–32. Repetir A→B→A con B fallida y cancelada: ambas A idénticas en la misma plataforma; fijar tolerancias P5 antes de comparar plataformas. Inspeccionar adjuntos con marcadores sintéticos por región: cero datos protegidos. |

Para cerrar U5 repetir los 100 ciclos de ABI por plataforma y los recorridos
aplicables en equipos físicos, incluido el mínimo Android anunciado. Separar
resultados de emulador, teléfono y tableta. Con músicos nuevos, pedir preservar,
encontrar una capa muda, corregir una nota y entregar la mezcla sin instrucciones.
Registrar ayudas, errores de destino y si distinguen copia, revisión y entrega.
Cualquier pérdida o envío involuntario impide aceptar el recorrido.
