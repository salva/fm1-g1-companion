# FM‑1 · Estudio de bolsillo

[Estudio](UI.md) · [Casos](USE-CASES.md) · [Ensayo Android](ANDROID.md) · [Contrato nativo](ABI.md)

**Reconocer una toma por su forma, seguir una capa de principio a fin y llevarse la música.**
En el tren, con una mano y sin cable, abro dos archivos llamados `proyecto.json`.
En uno, COZY entra en la cuarta vuelta. Toco su nombre, veo dónde aparece y
exporto el arreglo entero. No he cambiado una nota. Ésta es la prueba de diseño.

## Qué se puede tocar

En las capturas de [Biblioteca](android-capturas/biblioteca.png),
[Dispositivo](android-capturas/dispositivo.png), [Escucha](android-capturas/escucha.png)
y [Ayuda](android-capturas/ayuda.png) el texto técnico precede a la música,
dos exportaciones compiten con ella y una pestaña entera explica una ausencia.
Conservamos los avisos donde afectan a una decisión. El espacio ganado es para
la **cinta de vueltas**, una representación navegable del arreglo.

Esta especificación concreta la sección M de UI. El punto de partida es
[Flutter](../mobile/lib/main.dart) con [ABI v1](../mobile/lib/abi.dart) y
[resumen musical](../src/flash.rs). El ensayo documentado cubre Android 15
x86_64; iOS requiere validar integración y comportamiento en dispositivo.
La disponibilidad se decide por compilación, plataforma y documento:

| Capacidad comprobada | Superficie que habilita | Si falta |
|---|---|---|
| Lectura local, resumen y salidas v1 | Biblioteca → Toma → Exportar MIDI o JSON | Fallo de motor al inicio: explicar incompatibilidad, conservar archivos, dar acceso a ayuda y diagnóstico. |
| Reproductor H1 local | Escucha, transporte y minirreproductor | La ficha se llama **Toma**; la duración es un dato. Sin auriculares, triángulo de reproducción ni barra de progreso musical. |
| Render WAV / compartir nativo, independientes | Formato WAV / acción Compartir | Ofrecer únicamente formatos y destinos instalados. Guardar mediante selector no implica compartir. |
| Lectura G1 probada en esa plataforma | Dispositivo | «Primera copia» en Ayuda. No pedir permisos ni mostrar puerto desconectado sin adaptador. |

Una capacidad ausente no ocupa un botón. Una disponible pero temporalmente
bloqueada permanece con el motivo y la salida, por ejemplo «Termina la validación
para exportar». Un control sólo aparece con acción, resultado y recuperación
implementados. Sin edición, escritura al FM‑1, lotes ni comparación simultánea.

## Composición · una mesa de luz y una cinta

En teléfono, Biblioteca es la raíz y Toma una página con vuelta atrás. Con
audio, Biblioteca y Escucha son destinos persistentes; con ambos adaptadores
se alcanza **Biblioteca · Dispositivo · Escucha**. Si sólo hay G1, Biblioteca
y Dispositivo, con Toma dentro de Biblioteca. Mantener el orden durante toda
la sesión, incluso sin cable. Sin toma, Escucha permite elegir una en Biblioteca.

Ejemplo de composición a 390 puntos lógicos, datos ilustrativos. Las barras
representan pertenencia; sólo los números de parte y los nombres son selectores.

```text
 ‹ Biblioteca                             Ayuda
 ┌────────────────────────────────────────────┐
 │ Bruma                            Toma 7KC2 │
 │ 120 BPM        4/4       LOOP        00:16 │
 │ SONG · 8 vueltas         Parte 04 de 08    │
 └────────────────────────────────────────────┘
   Arreglo                              Lista
             01    02    03   [04]   05    …
   01 PIP    ▰     ▰     ▰     ▰     ▰
   02 COZY   —     —     —     ▰     ▰
   03 RIM    ▰     —     ▰     —     ▰
   Parte 04 · 2 capas incluidas
   01   PIP                     12 notas    ›
   02   COZY                     4 notas    ›
   Patrón y ritmo                           ›
   Origen e integridad                      ›
 ──────────────────────────────────────────────
   16 notas del patrón         [ Exportar… ]
```

* **Placa de cabecera.** Grafito `#202825`, texto marfil `#EFF1ED`, tempo
  en cifras tabulares de 32, compás y duración de 18, título de 22, cuerpo
  16/22 y etiquetas de 14. Fuente de sistema. Una línea fina de acento junto
  al ID une placa y fila de Biblioteca. En desplazamiento queda título e ID;
  nombre completo disponible en Origen. No inventar título ni número de revisión.
* **Cinta.** Papel `#EFF1ED`, superficie blanca continua, tinta `#19231F`,
  secundaria `#4D5C55`. Pistas numeradas con filetes turquesa, violeta, ocre,
  azul y magenta. Trazos sólidos alineados por vuelta; raya para ausencia.
  Selección verde `#00695C` con doble borde y rótulo. Cruce seleccionado
  descrito debajo. No dibujar notas individuales, forma de onda ni niveles a
  partir de recuentos. Naranja `#FF7847` con tinta oscura sólo para transporte
  real; cursor además con punta y línea de alto contraste.
* **Ritmo visual.** Módulo 4, márgenes 16, separación de secciones 24, radio
  12 en placa y hojas; filas separadas por líneas, sin tarjeta por dato.
  Una sola acción principal bajo el pulgar: Importar en raíz, Exportar en
  ficha, Reproducir con audio (Exportar pasa a acción secundaria etiquetada).
  Evitar que una barra flotante tape la última fila.
* **Respuesta.** Al seleccionar, desplazar sólo lo necesario para mostrar
  la columna en 160 ms y actualizar el texto inmediatamente. Vibración breve
  de selección si el sistema la permite, jamás a cada pulso. Con movimiento
  reducido, cambio directo. Nada late con un reloj decorativo.

## Recorridos y componentes

### 1 · De Archivos a la primera vuelta — UC01, 09–15, 40

**Biblioteca vacía.** «Trae una toma del FM‑1» → Importar archivo. Debajo:
«Proyecto JSON, captura ZIP o imagen BIN · hasta 4 MiB. Se guarda una copia
privada en este dispositivo». Enlace a Primera copia. Explicar que eliminar la
app puede eliminar sus copias. Sin pedir acceso global al almacenamiento.

**Con tomas.** Buscar por nombre o ID, limpiar búsqueda, lista de recientes.
Cada fila tiene nombre, tipo, ID, fecha de importación si se conoce y estado
textual. Distinguir fecha de captura. La toma abierta puede llevar una miniatura
de su cinta real, sin gestos propios; para el resto, mostrar tipo hasta disponer
de resumen vinculado a su huella. «Sin coincidencias» permite limpiar, nunca
sustituye el vacío inicial. Conservar consulta, posición y fila al volver.
Colecciones, filtros por metadatos y revinculación requieren índice persistente:
al incorporarlo, retirar sólo el vínculo con Deshacer y exigir misma huella al
relocalizar. No ofrecerlos por el mero hecho de listar archivos privados.

**Importar** → selector de un archivo → Copiando → Validando copia privada →
Toma. Cancelar selector devuelve al origen. Copia incompleta no entra en lista.
Una ya publicada pero incompatible sigue localizable; su ficha de fallo da
causa, ID, volver a validar y elegir otra. Distinguir exceso de tamaño,
extensión, lectura/integridad y perfil incompatible según evidencia disponible.
No prometer asociación de BIN y metadatos externos con selector único.
Abrir desde lista omite copiar, siempre relee. En espera, progreso indeterminado
con etapa; «Cancelar validación» sólo durante trabajo cancelable.

### 2 · Leer como músico — UC11, 18, 35

**Cinta de vueltas.** Fijar nombres a la izquierda y compartir desplazamiento
horizontal entre regla y filas. Una columna por entrada de `SONG.capas_por_parte`,
en orden, sin comprimir las vacías. Seleccionar cabecera cambia parte; tocar
nombre destaca la trayectoria completa de esa capa. La intersección responde
«02 COZY · incluida en 04 · 4 notas en el patrón» o «No incluida en 04».
La celda es tinta, no interruptor. Anterior/Siguiente junto al contador en
la vista estrecha. **Lista** alterna la misma selección con filas de parte,
cantidad y nombres; expandir muestra también ausencias de la capa elegida.
Una parte vacía dice «Sin capas incluidas», no «silencio».

**SONG inactivo:** mostrar «Una vuelta» y las capas del patrón; no presentar
combinaciones guardadas como secuencia activa. Sin datos de pertenencia no
fabricar una columna con todas las capas. Para una sola vuelta prescindir
del paginador. La ficha de capa muestra ID, instrumento o código desconocido,
notas y estado de `efectiva` según el perfil; no inferir Solo, silencio o
volumen de esa bandera. No confundir `parte` de instrumento con columna SONG.

**Patrón y ritmo** desglosa modo activo, BPM, compás, swing, ticks del bucle,
notas LOOP y STEP por separado; en STEP, pasos activos y ticks por paso.
Separar ataques del arreglo MIDI de notas del patrón. Cero es un valor;
ausencia de dato no lo es. Duraciones inferiores al segundo conservan
centésimas («0,50 s»). **Origen e integridad** distingue proyecto validado,
imagen comprobada e imagen sin referencia externa. La huella privada permite
detectar cambios posteriores, no autentica el origen. Mostrar información
adicional sólo si la devuelve el núcleo.

### 3 · Sacar la música — UC12, 36–38

Exportar abre una hoja con nombre, ID, modo, SONG, duración y texto «Arreglo
completo» para MIDI. Elegir un formato actualiza el resumen y el verbo final:

* **MIDI · `cancion.mid`**: tipo 1, 96 PPQ, pistas y ataques de la ABI.
  Sin timbres ni FX H1; tiempos redondeables, posibles colisiones y canales
  reutilizados tras 15 pistas musicales. No prometer reproducción del arpegiador.
* **Proyecto · `proyecto.json`**: para continuar en escritorio. Incluye
  componentes, ajustes H1 y posibles campos adicionales; revisar antes de
  compartir. No es el ZIP privado.
* **WAV**, cuando esté validado: mezcla estéreo H1, versión, 44,1 kHz/24 bits,
  duración, tamaño y límites de render. Independiente de la salida de audio.

«Guardar MIDI…» o equivalente abre el selector del sistema una vez. Cerrar
la hoja no crea archivos. Tras el selector: «Entregado al selector. Destino
sin verificar» o «Cancelado. Tu copia sigue aquí». Si se implementa Compartir,
abrir la hoja nativa con un único archivo y tipo correctos, anclada al botón
en iPad. No afirmar recepción ni incluir diagnóstico, rutas o captura.

### 4 · Cuando hay audio o aparato — UC02–07, 19–20, 40, 46

**Escucha.** La placa muestra motor y versión. Sobre la navegación, tiempo
actual/total, posición ajustable, Inicio, Reproducir/Pausa y Detener. Al salir,
minirreproductor con título, estado y pausa; tocar título regresa. Cursor de
audio independiente del borde de selección. «Escuchar desde parte 04» exige
límites temporales del motor. Repetir entre dos marcas ordenadas dentro de la
duración o quitarlas; ofrecer entrada de tiempo además de arrastre. No cambia
SONG ni lo exportado. No sustituir H1 por otro motor ante fallo.

**Dispositivo.** Elegir par de puertos → permiso del sistema cuando proceda →
consultar identidad y capacidades → alcance privado «Copia + proyecto» o
«Sólo copia» → leer → verificar → publicar ZIP → reabrir → convertir.
Dirección visible «FM‑1 → teléfono». Avisar que se lee lo persistido, RAM
incierta. Ambigüedad: aislar equipo; ocupado: esperar autoguardado. Mostrar
bytes sólo si medidos. Cancelar lectura espera liberación o caducidad; durante
publicación no cancelar ese archivo. Tras publicar, permitir omitir proyecto.
Dos resultados separados: ZIP pendiente de verificación o verificado, proyecto
creado o fallido; reintentar conversión desde ZIP verificado. Abrir es explícito.
Al perder cable, sesión o permiso, descartar parcial propio y empezar con nueva
elección, nunca continuar en otro equipo.

**Ayuda sin red.** Primera copia remite a la guía externa de UC46, con sus
condiciones de parada; un bucle no sustituye la imagen. Secciones plegables
para formatos, recuperación, créditos y versiones. UC41: vista previa de
diagnóstico con etapa, causa y siguiente paso; copiar sólo por petición,
sin nombres, rutas, huellas, contenido musical ni bytes de flash.

## Contrato de estado y retorno

La vista proyecta [biblioteca](../mobile/lib/library.dart), [sesión](../mobile/lib/session.dart)
y resultado nativo. Estas reglas son verificables aunque cambie la composición:

| Estado propietario | Transición y garantía |
|---|---|
| Documento | ID privado + huella + resumen + bytes MIDI/JSON de una misma validación. Comprobar huella antes y después; publicar selección sólo al confirmar sesión. Nunca juntar título nuevo y bytes previos. Un candidato fallido no se convierte en activo. |
| Navegación | Ruta, búsqueda, desplazamiento, parte, capa por ID y vista lista/cinta son locales. Conservar al rotar o abrir hoja. Nueva toma: primera parte disponible, sin capa destacada. Restaurar selección sólo si coincide documento y sigue siendo válida. |
| Trabajo único | Reposo → importación → validación → reposo, o reposo → MIDI/JSON → reposo. Registrar etapa antes del selector. Impedir doble toque y segunda tarea. Cancelar → «Cancelando…» hasta cierre efectivo. Ignorar callbacks de generaciones caducadas. |
| Ciclo de vida | Al ocultarse invalidar resultado en memoria y cancelar trabajo nativo. Si el selector responde antes de `resumed`, esperar primer plano. Reenumerar archivos privados, resolver ID sólo en esa lista, cotejar huella y revalidar. Nunca confiar en una ruta o validación guardada. |
| Interrupción | Importando: buscar copia privada antes de repetir. Validando: volver a abrir. MIDI/JSON: «Destino incierto. Compruébalo antes de repetir». Aviso persistente con Entendido antes de otra entrega; nunca reenviar. Sesión ilegible, ausente o alterada: volver a Biblioteca, sin exportar datos antiguos. |
| Audio, si existe | Preparando → reproduciendo → pausa, fin o error. Pausa conserva posición; detener vuelve a cero y anula autoarranque pendiente. Cambio de toma invalida audio y marcas. Llamada, pérdida de foco, bloqueo o cambio de salida pausan; reanudación manual. |

Atrás cierra teclado, hoja, detalle o ruta, un nivel cada vez; no equivale a
cancelar una operación externa. Tarea visible al navegar. Un aviso de riesgo
prevalece sobre «Copia reabierta»; los mensajes de éxito no desplazan la cinta.

## Adaptación Flutter · UC39

* Usar espacio útil de `SafeArea` y `LayoutBuilder`, no modelo de dispositivo.
  Menos de 600 px lógicos: una columna. Reservar 104 para nombres y al menos
  48 por vuelta; si no caben tres y el nombre, iniciar en Lista. A 600–839,
  ampliar cinta y colocar detalle bajo ella. Desde 840, si caben 320 para
  Biblioteca y 480 para ficha más separador, dos paneles coordinados. Con
  bisagra, mantener cada panel en una zona continua. En horizontal bajo,
  plegar placa al desplazar y usar hoja a pantalla completa.
* Medir con `TextScaler` real, sin topar escala. Si las etiquetas no caben,
  apilar valores y acciones, pasar a Lista y permitir desplazamiento vertical.
  Respetar `viewInsets` del teclado y áreas de gesto. Una sola superficie de
  desplazamiento vertical por panel. Preservar selección al cambiar de diseño.
* Android: Material 3, retroceso predictivo con `PopScope`, selector de
  documentos y barras de sistema legibles de borde a borde. iOS: título y
  retorno de ruta nativos, gesto lateral preservado, Archivos, hoja con Cerrar
  y margen del indicador de inicio. No capturar el borde al desplazar la cinta.
* Objetivos de al menos 48 × 48 lógicos, separación 8 entre acciones críticas.
  Contraste mínimo 4,5:1 en texto normal y 3:1 en gráficos informativos,
  foco y texto grande. `Semantics` por selector y resumen de fila; excluir
  trazos repetidos. Ejemplo: «Parte 4 de 8, dos capas, seleccionada».
  Anunciar cambio de etapa y error una vez, nunca cada tick. Orden de foco:
  título → resumen → parte → capas → detalles → acción. Al cerrar, devolver
  foco al invocador. Tab, flechas, Intro y Escape con teclado externo, sin
  interceptar la búsqueda. Ninguna acción exige mantener pulsado, deslizar
  o distinguir un color.

## Aceptación antes de publicar

| Prueba | Resultado observable |
|---|---|
| M1 · Modo avión, instalación vacía, perfil v1 | Importar visible en primer encuadre. Sin permisos de cable, audio, WAV, compartir ni destinos vacíos. Cancelar selector conserva la raíz. |
| M2 · `prueba.bin` de [Android](ANDROID.md) | LOOP, 120 BPM, 4/4, 0,50 s, un ataque, dos pistas, imagen sin referencia. MIDI 71 bytes y JSON 59 517 en ese fixture; cotejar bytes con escritorio y reimportar JSON como proyecto. |
| M3 · Dos nombres iguales, 16 partes, una vacía, capa sin notas | Distinguir por ID, seguir capa hasta parte 16, alternar Lista y cinta sin perder cruce. Parte vacía conserva su sitio. Seleccionar no cambia bytes exportados. |
| M4 · Archivo mayor de 4 MiB, incompatible, copia modificada y registro ilegible | Ningún parcial visible. Fallo identificable, resto de biblioteca accesible, sin entrega del candidato. |
| M5 · Doble toque, cancelar validación, suspender y matar proceso con selector abierto | Una sola tarea; ningún resultado tardío. Tras reinicio revalidar, indicar destino incierto si procede y no repetir entrega. |
| M6 · 320 × 568, 390 × 844, paisaje, pantalla dividida y tableta; texto al 200 % | Sin desbordes ni controles tapados. Importar → identificar parte → exportar → volver a búsqueda con TalkBack y VoiceOver, también sólo con teclado. Foco restaurado. |
| M7 · Con audio habilitado | Detener durante preparación, recibir llamada y desconectar auriculares: ningún arranque espontáneo. Repetir pasaje deja intacta la entrega completa. |
| M8 · Con G1 habilitado | Retirar permiso a mitad de lectura y fallar conversión tras verificar: primer caso sin copia nueva válida, segundo con ZIP reutilizable. |

Registrar por plataforma versión, dispositivo, capacidades y evidencia de cada
recorrido. Probar widgets y árbol semántico con datos controlados; comprobar
selectores, interrupciones, lector y gestos en Android e iOS reales. Una
captura del emulador no certifica el retorno de Archivos ni el audio físico.
