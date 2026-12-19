# FM‑1 Companion · Diseño de interacción

[Casos de uso](USE-CASES.md) · [Maqueta navegable](studio.html) · [Plan](PLAN.md)

Diseño objetivo, no inventario de funciones instaladas. La maqueta ilustra
jerarquía y densidad con datos de ejemplo; los controles de producto y sus
estados se especifican aquí. Los números UC identifican rutas y pruebas.

## Decisión principal

**Un estudio por canción, con el transporte siempre a mano.** Al abrir un tema
veo su forma, puedo escucharlo y sé qué capa voy a tocar. Para cambiar el bajo
selecciono su nombre, abro Sonido y muevo K1. Para corregir una nota voy a
Notas. En ambos sitios permanecen la misma capa, parte y revisión. Para guardar
lo que hay en el aparato entro por «Descargar del FM‑1», sin abrir antes un tema.

### Referencias consultadas y diferencias deliberadas

| Referencia | Convención adoptada | Límite del FM‑1 |
|---|---|---|
| Ableton Live [Arrangement](https://www.ableton.com/en/live-manual/12/arrangement-view/) y [Session](https://www.ableton.com/en/live-manual/12/session-view/) | Tiempo de izquierda a derecha, filas estables de pista, transporte independiente, edición contextual. | Cada columna SONG es una vuelta. No hay lanzamiento de clips, ni arrastrar audio a la cuadrícula. |
| [Editor MIDI de Live](https://www.ableton.com/en/live-manual/11/editing-midi-notes-and-velocities/) | Regla, teclado vertical, carril de velocidad alineado y selección vinculada. | No inventar duraciones ni cuantizar la toma al abrir. |
| [Novation Components para Circuit Tracks](https://support.novationmusic.com/hc/en-gb/articles/360020976619-Circuit-Tracks-Components-guide) y [editor de síntesis](https://support.novationmusic.com/hc/en-gb/articles/360013039659-Circuit-Synth-Editor-Guide) | Estado del aparato visible, recibir separado de guardar en ordenador, controles agrupados por función. | Una canción vigente; sin cuenta, banco ficticio de canciones, sincronización en vivo ni envío. |
| [u-he Diva](https://u-he.com/products/diva/) | Nombre del sonido sobre módulos, potenciómetros con marca de posición y envolvente legible de izquierda a derecha. | Sólo parámetros de H1. Sin módulos de osciladores ajenos, madera ni tornillos decorativos. |
| [Logic Pro, Step Sequencer](https://support.apple.com/guide/logicpro-ipad/use-edit-modes-lpip92c1e9a1/ipados) | Pasos agrupados, vista por atributo y detalle del paso. | Ocho posiciones totales por paso, no ocho por capa. Sin probabilidad, automatización ni gate editable. |
| [H1, panel y enumeraciones](https://github.com/jakehandy/h1/blob/144e131c909aeb47dbd3bfa72fbbc2de2a3383e9/core/ui.c) | LOOP, STEP, SONG, K1–4, ENV, LFO y FX junto al vocabulario español. | Las ediciones son locales. Los nombres técnicos ayudan a volver al aparato, no indican una conexión. |

## Estructura de escritorio

```text
 Archivo   Biblioteca   Descargar del FM‑1    Ayuda      USB: Sin conectar
 ▶  ■  00:00 / 00:40   120 BPM  4/4   Bruma · r03 local    ↶ ↷  Guardar copia  Exportar
 ─────────────────────────────────────────────────────────────────────────────────────
 Capas              Arreglo | Notas | Pasos | Mezcla           Inspector   [plegar]
 01 URCHIN 3   S M  SONG ✓  Parte 03/10   ← → Duplicar Quitar  Capa 01 · URCHIN 3
 02 PIP 4      S M  01  02  03  04  05  06  07  08  09  10    Sonido | ENV | LFO
 03 COZY 8     S M  ▰   ▰   ▰   ▰   ▰   ▰   ▰   ▰   –   –    K1   K2   K3   K4
 …                  …                                          Volumen 98
 ─────────────────────────────────────────────────────────────────────────────────────
 Patrón activo: LOOP · 56 notas → 329 ataques en SONG      Motor H1 · Tareas (0)
```

Esquema de zonas; en la matriz real **cada fila se alinea** con su capa.
Biblioteca y tareas son paneles con retorno al estudio. No encadenar cuadros
de diálogo ni apilar todas las herramientas verticalmente. Siempre existe una
salida a la tarea anterior con su selección. Un proyecto por ventana, ninguna
sesión de aparato implícita. El nombre del documento nunca es el del puerto.

* **Escala**: lienzo de referencia 1440×900, márgenes 16, módulo 4, barra
  de archivo 48, transporte 64, estado 32, pistas 192, inspector 304,
  resto flexible. A partir de 1200 px, tres zonas; 840–1199, inspector
  desplegable y nombres fijos; por debajo de 840, dos filas de transporte,
  menú Archivo, capa desplegable y una herramienta por vez. Medir espacio
  tras escalar texto. Si no cabe una rejilla, desplazar sólo el lienzo con
  cabeceras sincronizadas y ofrecer lista; no reducir objetivos a puntos.
* **Superficies**: grafito `#202825` para transporte, fondo `#EFF1ED`,
  panel `#FFFFFF`, texto `#19231F`, secundario `#4D5C55`, selección verde
  `#00695C`, acción de escucha `#FF7847` con texto oscuro. Acentos de pista
  turquesa, violeta, ocre, azul y magenta repetibles con número. Tinta de
  pista sólo para trazo o fondo pálido, no para texto pequeño sobre blanco
  sin medir contraste. Tipografía del sistema, 14/20 normal, títulos 18/24,
  números tabulares, 12 mínimo auxiliar. Evitar mayúsculas salvo panel H1.
* **Gramática**: contorno y etiqueta = seleccionado; cursor vertical y
  triángulo = reproduciendo; relleno con trazos de notas = incluido; raya
  = excluido; trama y candado = protegido; alerta con texto = fallo.
  Selección, pertenencia y audibilidad pueden coexistir. Sin medidores
  simulados. Al mover un control mostrar valor; al soltar validar una vez.
* **Estado compartido**: documento, revisión, capa por ID, parte seleccionada,
  herramienta, modo activo, posición de escucha y tarea son independientes.
  Navegar no modifica música. Tras reordenar seguir la parte movida;
  al quitar seleccionar la siguiente o la anterior al final. Al cambiar
  revisión revalidar índices de nota y slot; limpiar selección inválida
  avisando. Al abrir otro proyecto volver a Arreglo, primera capa ocupada y
  primera parte si existen. Guardar zoom y desplazamiento por herramienta.

## Pantallas y recorridos

### I · Inicio, dispositivo y tareas — UC01–08, UC46

Sin documento: **Abrir proyecto o copia**, **Descargar del FM‑1**, Biblioteca,
últimas revisiones locales con fecha, «Recuperar sesión» si procede. Sin
recientes explicar formatos; un archivo perdido ofrece Localizar o Retirar
de recientes. No lanzar un asistente USB al inicio.

1. **Origen**. Estado USB con texto: sin conectar / elegir / consultando /
   G1 lectura / sólo bucle confirmado / sin respuesta / ocupado / permiso
   denegado. Mostrar pares con puerto completo y actualizar. Consultar sólo
   selección explícita. Si hay ambigüedad, aislar equipo y volver a enumerar.
   Mostrar firmware, versión o «desconocida», mapa y operaciones. Si el
   dispositivo cambia volver al origen. No usar la identidad como serie.
2. **Alcance**. Por defecto «Copia privada + proyecto», alternativa «Sólo
   copia». Mostrar `FM‑1 → este equipo`, nombres ZIP y JSON, carpeta, espacio
   y estado RAM. «Se lee lo guardado. No podemos confirmar cambios en memoria».
   Ocupado: «Detén la reproducción y espera al autoguardado» con Reintentar.
   Sin capacidad de flash: ayuda «Primera copia» con la secuencia completa
   UC46; si H1 lo confirma, ruta separada «Guardar bucle parcial (.syx)».
   Ficha de bucle con notas, validación, preescucha genérica y MIDI parcial
   cuando disponibles. CRC fallido: «Material sin validar», guardar aparte
   sin habilitar escucha ni exportación. Nunca degradar la descarga.
3. **Progreso**. Una tarea identificada por equipo y destino, accesible desde
   el pie. `Reservando → Leyendo 640/1024 KiB → Validando → Guardando ZIP →
   Reabriendo → Convirtiendo → Guardando proyecto`. El 100 % leído no es éxito.
   Cancelar lectura → «Cancelando…» hasta liberación o caducidad; al publicar
   bloquear cancelación de ese archivo y aclarar el punto de compromiso.
   Después «Omitir proyecto». Cerrar durante tarea: Esperar o Cancelar si
   es interrumpible. Impedir segundo trabajo sobre ese puerto.
4. **Resultado persistente**. Dos filas con alcance, estado, ubicación y
   acción propia. «Copia verificada. No se pudo crear el proyecto» → Mostrar
   ZIP / Reintentar conversión / Elegir otra carpeta. Sin cambiar estudio hasta
   Abrir. Al fallar antes del ZIP: «No hay copia nueva» y reintentar desde
   origen. Si se publicó pero no se pudo releer: «Guardada, verificación
   pendiente», nunca éxito. Tras caída volver a comprobar antes de ofrecer.

### B · Biblioteca e inspección — UC09–17, UC34–35

```text
 Biblioteca / Ensayos   [Buscar…]  Tipo ▾ Estado ▾ Fecha ▾   + Añadir   Importar
 Colecciones        Nombre · tipo       Tomada / importada   Integridad   Perfil
   Ensayos          Bruma · toma 2       19 dic 20:51         Verificada   G1
   Directos         Bruma · mezcla A     — / 20 dic           Proyecto    H1
   Sin colección    Patio · BIN          — / 21 dic           Sin ref.     ?
 Selección 2        Comparar A/B   Añadir a colección   Retirar referencia
```

* Elegir/cambiar raíz, reindexar, crear colección, nombrar y ordenar. Separar
  tomas, proyectos, revisiones y entregas mediante filtros. Detalle con origen,
  fecha y zona, huella abreviada ampliable, relación con fuente y ramas, alcance,
  integridad con fecha y compatibilidad por separado. Acciones **Verificar**,
  **Abrir**, **Extraer** (proyecto, paquete o componentes disponibles), **Localizar**.
  Abrir musicalmente sólo lo compatible; mantener accesible la ficha de errores.
* Importar muestra par BIN/JSON detectado y permite corregir asociación; ZIP
  ambiguo, conflicto, parcial o sin referencia mantienen estados distintos.
  Ocultar datos binarios en resúmenes; «Detalles técnicos» da versión, offsets
  y secuencias. Sin referencia inicial, verificar después distingue integridad
  local de origen. Importación múltiple: vista previa, colisiones y duplicados,
  cola con estados por fila, cancelar actual antes de publicar y pendientes,
  conservar confirmados, señalar lote parcial y reintentar fallidas.
* Ficha musical: vigente, vacía confirmada, parcial, incompatible o
  indeterminada. Listar lo recuperable y ausente, sin inferir «vacía» por
  error de lectura. Paquete: `cancion.mid` y `cancion.wav` del arreglo en
  modo activo frente a `loop.mid` y `loop.syx` del bucle bruto.
* Dos tomas → **Comparar imágenes** relee y coteja binarios, no ZIP. Mostrar
  «Idénticas» o «Discrepancia · estabilidad pendiente» y conservar ambas.
  En Primera copia pedir dos lecturas independientes y repetir cotejo con
  archivo reabierto en segundo soporte antes de indicar preservación completa.
* Revisiones como árbol con padre, instante, acción, activa y guardadas con
  nombre. Abrir una rama no destruye otras. Retirar vínculo tiene Deshacer;
  ningún comando de borrado físico. Reindexar informa recuperados, faltantes
  y conflictos. Si se pierde la raíz ofrecer Localizar o Cambiar, nunca vaciar.
* Dos seleccionados → **Comparar**: A y B con origen, fechas, diferencias de
  estructura, mezcla y notas; escucha alternada con posición común, aviso y
  reinicio si excede la duración. Salir devuelve documento anterior; «Abrir B»
  sí lo cambia. Si falla la interpretación sólo comparar datos conocidos.

### T · Transporte y contexto — UC18–21, UC34–35

Transporte local: inicio, reproducir/pausa, detener, tiempo actual/total,
posición musical y regla navegable. Pulsar regla mueve cursor, no edita.
Seleccionar rango y «Repetir escucha» delimita únicamente el audio local;
mostrar límites, quitar con la misma acción. Detener vuelve al inicio;
pausa conserva posición. El cursor sigue la reproducción, nunca roba foco
ni modifica la parte seleccionada. No enviar PLAY al sintetizador.

`Preparando rN → Reproduciendo → Pausa / Fin / Error`. Durante preparación,
detener cancela también el autoarranque. Confirmar una edición detiene,
invalida audio y acota posición; ningún resultado tardío arranca el reproductor.
Mostrar **Motor H1 + versión** o «Genérico · sólo bucle». Tarjeta de audio:
MASTER al máximo sujeto al límite H1, mezcla digital, sin altavoz ni cola extra.
Sin salida: elegir salida o exportar WAV. Error H1 no cambia de motor.

El resumen abre información de compás, duración, modo, capas, notas, ajustes
y procedencia. Estado de revisión: «Borrador», «Guardando…», «r12 local»,
«Copia guardada en …» o «No guardado». Antes de perder un borrador:
Aplicar / Descartar / Seguir editando. Fallo: conservar borrador y última
revisión, permitir corregir o guardar aparte. Al cambiar externamente
el archivo: reabrir o guardar variante. Deshacer y rehacer no reescriben el
origen. Si se bifurca, Rehacer ofrece las ramas disponibles.

### A · Arreglo — UC18, UC21–22, UC28–30

* **SONG** es un interruptor independiente. Apagado: conservar matriz en
  consulta, mostrar «Una vuelta · Solo > Silencio» y acción Activar SONG.
  Regla completa: Solo > SONG > Silencio. Cada canal etiqueta M o la
  pertenencia anulada «Guardado · sin efecto por …» cuando corresponda.
  Sin partes, al activar crear una con todas las capas disponibles.
* Cabecera de columna selecciona la parte; control aparte «Escuchar desde
  aquí» mueve transporte. Cabecera de fila selecciona capa. Una celda es un
  interruptor de pertenencia, **no** selector ni lanzador. Icono, estado
  accesible y texto «Incluir/Quitar capa 02 en parte 04». Vista previa de notas
  del patrón repetida a escala; vacía incluida = contorno con ✓ y «sin notas».
  Primera edición de capa implícita preserva el resto de columnas.
* Duplicar, mover izquierda/derecha, quitar. Mostrar `n/16`, duración y
  motivo del límite. Duplicar selecciona la copia; es otra combinación del
  mismo patrón. Una parte sin capas no se salta.
* «¿Por qué no suena?» muestra en orden: modo, ataques disponibles y ocultos,
  capas habilitadas, Solo, SONG o silencio, volumen, salida. `S` y `M` son
  ajustes persistentes, no escucha temporal. Identificar qué prevalece y
  ofrecer Ir al control. Las notas sin capa se muestran en fila «Sin capa»
  sin interruptores y no se silencian por máscaras. Con capas desactivadas
  mostrar el instrumento actual y las capas almacenadas en consulta.

### N · Notas y pasos — UC22–27

Pestañas **Notas (LOOP)** y **Pasos (STEP)** inspeccionan sin activar.
Selector separado «Patrón activo» con resumen del cambio y confirmación si
está vacío. Patrón inactivo en consulta con «Activar para editar». Mostrar
«Cambiarás todas las vueltas», tempo, swing y compás. Nunca deducir modo
de la pestaña. Transponer indica modo, capa, número de notas y ocultas
antes de aplicar; falla el conjunto si una sale del rango.

Editar BPM (40–240) en transporte y swing (0–100) en la barra de patrón.
Swing no recoloca notas LOOP grabadas. En Pasos, selectores 1/8, 1/16,
1/32 y 1, 2, 4, 8, 16, 32, 64 o 128 compases. Inspector de posición:
«Instrumento actual» o capa numerada habilitada, nota 0–127 y velocidad 1–127.

* **LOOP**: teclado vertical (Do4 = MIDI 60), regla compás/tiempo/tick
  adaptada al compás, 96 ticks por negra, zoom ± y Ajustar. Carril de velocidad
  bajo el piano roll. Selección de una barra o velocidad vincula el inspector:
  nota 0–127, inicio desde 0, duración positiva, velocidad 1–127; Aplicar,
  Cancelar, Borrar. Seleccionar hueco propone inicio según rejilla, no inserta
  hasta confirmar. Lista exacta ordenada por tick y orden de origen, incluidos
  eventos simultáneos y liberaciones sueltas. Tramas con candado para finales
  ambiguos, no dibujar una duración como cierta. Mostrar límite de eventos,
  solapes y fin inválido junto al campo. Opción de entrada exacta sin ajuste.
* **STEP**: páginas de 16 columnas con agrupación musical y ocho filas
  numeradas de posición compartida; alternar vista Nota/Velocidad. Cada
  celda indica además capa o «Actual». Seleccionar paso y posición carga
  valores existentes; una vacía propone capa seleccionada y valores iniciales.
  Acción Añadir o Sustituir explícita e independiente de Vaciar. Al llenarse
  no robar posición. Rejilla, swing, compases solicitados/efectivos, pasos
  activos de 64 y contador de ocultos. Pasos ocultos rayados y de consulta.
  Prever recorte antes de acortar, ofrecer ampliar. Indicar swing inactivo
  a 1/32 y duración real en patrones impares. Gate de H1 en consulta.

### S · Mezcla e inspector — UC25, UC30–33

Mezcla presenta canales verticales con número, sonido, Solo, Silencio y
fader con valor. El canal **FX de mezcla** queda separado. Elegir canal o
fila enfoca el mismo inspector. Sin vúmetros hasta disponer de señal medida.

* **Sonido**: familia y algoritmo con búsqueda, vista previa del alcance
  «LOOP + STEP de la capa 03; conserva sus controles». K1–4 en orden físico,
  nombre de función si el perfil lo acredita. Sin paleta para códigos reservados.
* **ENV**: Attack, Decay, Sustain, Release con traducción y curva esquemática
  sin tiempos inventados. **LFO**: SINE/TRI/RAMP/SQR/STEP/DRIFT, Rate, Depth
  y destino PITCH/K1–4/LEVEL/PAN. **FX de mezcla**: Echo, Time (1/32, 1/16,
  1/8T, 1/8, 3/16, 1/4, 3/8, 1/2), Space y Tone centrado en 50. Identificar
  banco actual; sin él explicar por qué no se edita.
* Potenciómetros con arco, marca, nombre y valor editable. Arrastre vertical
  y flechas, Mayús para precisión, Escape revierte el gesto. Un cambio válido
  crea una revisión al soltar o confirmar. Sin promesa de monitorización en vivo.

### E · Guardar, exportar, compartir — UC12, UC34–38

**Guardar copia** crea JSON con nombre nuevo. **Exportar** abre resumen de
revisión, modo activo, SONG, Solo, duración y destino, sin usar la selección
temporal. MIDI: tipo 1, 96 PPQ, número de pistas, ataques, canales repetidos
tras 15, colisiones y redondeos, sin sonido H1 ni garantía de arpegiador.
WAV: estéreo 44,1 kHz/24 bits, duración, tamaño, motor y límites de T.
No mezclar exportación con «Extraer paquete» de B. Enviar JSON advierte
de ajustes incluidos; sólo se comparte el archivo elegido, nunca el ZIP
de forma implícita. Preflight incompatible bloquea con explicación. Mostrar
progreso cancelable antes de publicar, ubicación verificada, Mostrar archivo
o reintentar en otro destino. Una revisión nueva no renombra el resultado.

### R · Simulación y límites — UC42–45

Biblioteca → **Simular restauración**. Cabecera «Sólo en memoria · sin
escritura». Dos columnas **Actual → Copia anterior**, fechas, perfil,
huellas, intercambiar y volver a verificar. Resumen musical, alcance de
ajustes, sectores y bytes; cero diferencias explícito. Rechazo identificado
si cambia zona protegida o perfil. «La versión no identifica una unidad».
Termina en Cerrar. UC43 sólo explicación de alcance hasta adaptador probado.
UC44–45 sin ruta, atajo ni botón oculto en producción. Futuro entorno de
prueba separado: precondiciones y copia previa → plan y consentimiento
específico → punto irreversible sin cancelar → relectura y arranque comprobado
o estado indeterminado con recuperación obligatoria. Nunca reutilizar la
confirmación de simulación para escribir.

### M · Teléfono y tableta — UC01–07, UC09–15, UC18–20, UC35–41, UC46

```text
 Biblioteca         Dispositivo         Escucha
 [Buscar]           G1 · Sólo lectura    Bruma · r3 local
 Recientes          FM‑1 → Teléfono     00:12 ━●━━ 00:40
 Bruma · Proyecto   ● Copia + proyecto   |◀    ▶    ■
 Patio · Sin ref.   ○ Sólo copia        Parte 04 · 5 capas
 [Importar]         [Descargar]         [Compartir…]
```

Tres destinos inferiores. **Biblioteca** conserva búsqueda y colección;
detalle apilado con ficha B, verificación, extracción, gestión por menú y
«Escuchar». **Dispositivo** sigue I en pantallas sucesivas con permiso USB
y destino privado primero. Primera copia sólo guía externa. **Escucha**
abre T, partes como lista, detalle de capas, ajustes en consulta y hoja E
con JSON/MIDI/WAV → selector nativo. Minirreproductor al navegar. Atrás
vuelve un nivel sin perder tarea; volver de suspensión muestra verificación
y tareas interrumpidas. Bloqueo, suspensión o permiso USB revocado invalidan
la sesión en curso; aplicar UC06–07, recuperar documento, pedir permiso y
elección de puerto de nuevo. Pérdida de foco, llamada o cambio de salida
pausan audio; sólo reanudar por acción del usuario.
Tablet permite lista y detalle contiguos. Sin editor avanzado, lotes,
comparación dual ni restauración. Sin documento, Escucha enlaza a Biblioteca.

## Acceso, errores y aceptación — UC39–41 y todas las pantallas

* Tab recorre zonas; flechas navegan dentro de rejillas, Inicio/Fin extremos,
  Intro activa la celda enfocada, Escape cancela edición o vuelve al origen.
  Espacio reproduce/pausa fuera de controles interactivos. Ctrl/Cmd+O abrir,
  +S guardar copia, +Z deshacer, +Mayús+Z rehacer, +E exportar. No capturar
  atajos del campo de texto ni disparar acciones detrás de un diálogo.
* Foco visible y restaurado al cerrar. Alternativa por lista y botones a
  cada gesto. Nombre accesible con capa, parte/paso, estado y motivo de
  bloqueo; anunciar cambios de etapa y errores, no cada tick. Objetivos de
  al menos 32 px lógicos con ratón, 48 táctiles, contraste 4,5:1 en texto
  normal y 3:1 en controles. Probar teclado, lector, alto contraste, 200 %
  de texto, movimiento reducido, 1280×720, 840×600 y 360×800 en móvil.
* Mensaje persistente en contexto: **qué pasó · qué se guardó · qué hacer**.
  Ejemplo: «Se perdió el cable al leer. No hay copia nueva. Conecta el FM‑1
  y vuelve a elegir el puerto». Ayuda → Diagnóstico: versión, perfil, etapa,
  código y remedio; previsualizar y copiar texto sin rutas, nombres ni bytes.
  Créditos del motor y ayuda disponibles sin red en ambas familias.
* Validar todos los recorridos de [USE-CASES](USE-CASES.md), incluidos los
  desvíos y las diez pruebas transversales. En una prueba con músicos nuevos,
  pedir sin instrucciones: preservar una toma, encontrar una capa muda,
  mover una nota, crear un acorde y entregar una mezcla. Registrar errores
  de destino, cambios musicales accidentales, ayudas solicitadas y si cada
  persona distingue copia, revisión y exportación. Ningún error de pérdida
  o envío involuntario es admisible. No llamar validado a un flujo por
  disponer sólo de una maqueta.
