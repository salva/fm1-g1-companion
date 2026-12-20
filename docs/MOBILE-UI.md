# FM‑1 · Estudio de bolsillo

[Casos móviles](MOBILE-USE-CASES.md) · [Plan móvil](MOBILE-PLAN.md) · [Arquitectura](MOBILE-ARCHITECTURE.md) · [Estudio](UI.md) · [Ensayo Android](ANDROID.md)

**Reconocer una toma por su forma, corregirla de oído y llevarse la música.**
En el tren, con una mano y sin cable, abro dos archivos llamados `proyecto.json`.
En uno, COZY entra en la cuarta vuelta. Toco su nombre, compruebo por qué
no suena, corrijo una nota y escucho el cambio en todas sus apariciones.
Guardo una variante y comparto la mezcla. La toma original sigue intacta.

## Qué se puede tocar

En las capturas de [Biblioteca](android-capturas/biblioteca.png),
[Dispositivo](android-capturas/dispositivo.png), [Escucha](android-capturas/escucha.png)
y [Ayuda](android-capturas/ayuda.png) el texto técnico precede a la música,
dos exportaciones compiten con ella y una pestaña entera explica una ausencia.
Conservamos los avisos donde afectan a una decisión. El espacio ganado es para
la **cinta de vueltas**, una representación navegable del arreglo.

Los casos móviles M01–35 y el plan R0–5 amplían UI M y UC40: **Escucha →
Editar** abre el estudio local completo (M13, M15–26). El punto de partida es
[Flutter](../mobile/lib/main.dart) con [ABI v1](../mobile/lib/abi.dart) y
[resumen musical](../src/flash.rs). El ensayo documentado cubre Android 15
x86_64; iOS requiere validar integración y comportamiento en dispositivo.
La disponibilidad se decide por compilación, plataforma y documento:

| Capacidad comprobada | Superficie que habilita | Si falta |
|---|---|---|
| Lectura local, resumen y salidas v1 | Biblioteca → Toma → Exportar MIDI o JSON | Fallo de motor al inicio: explicar incompatibilidad, conservar archivos, dar acceso a ayuda y diagnóstico. |
| Reproductor H1 local | Transporte y minirreproductor en Escucha | Sin motor, Escucha mantiene ficha, edición y entregas compatibles. Explicar la ausencia sin simular reproducción. |
| R2 · Render WAV y salida del sistema | Guardar y Compartir son acciones distintas. Compartir es obligatorio en Android para JSON, MIDI y WAV. | Un fallo de formato no bloquea los demás. Sin hoja funcional no se acepta R2 Android. |
| R3 · Proyecto compatible e historial | Editar, Historial y diagnóstico de capa desde Escucha | En una captura ofrecer Extraer proyecto si es interpretable; explicar si sólo puede preservarse. |
| Lectura G1 probada en esa plataforma | Dispositivo | «Primera copia» en Ayuda. No pedir permisos ni mostrar puerto desconectado sin adaptador. |

Una capacidad ausente no ocupa un botón. Una disponible pero temporalmente
bloqueada permanece con el motivo y la salida, por ejemplo «Termina la validación
para exportar». Un control sólo aparece con acción, resultado y recuperación
implementados. El prototipo v1 no edita. El estudio objetivo no escribe en el
FM‑1 ni inicia tráfico USB desde el transporte o el editor.

## Composición · una mesa de luz y una cinta

En teléfono, Biblioteca y Escucha son destinos persistentes desde R1. Abrir
una toma lleva a su ficha en Escucha; Atrás devuelve a la fila de origen.
Con adaptador G1 se alcanza **Biblioteca · Dispositivo · Escucha**. Mantener
el orden durante toda la sesión, incluso sin cable. Sin toma, Escucha permite
elegir una en Biblioteca. Editar depende del proyecto, no de la salida de audio.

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
  ficha, Reproducir con audio (Editar y Exportar son acciones etiquetadas).
  Evitar que una barra flotante tape la última fila.
* **Respuesta.** Al seleccionar, desplazar sólo lo necesario para mostrar
  la columna en 160 ms y actualizar el texto inmediatamente. Vibración breve
  de selección si el sistema la permite, jamás a cada pulso. Con movimiento
  reducido, cambio directo. Nada late con un reloj decorativo.

## Recorridos y componentes

### 1 · De Archivos a la primera vuelta — M01–05, M10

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

**Importar archivo** → selector de un archivo → Copiando → Validando copia privada →
Toma. Cancelar selector devuelve al origen. Copia incompleta no entra en lista.
Una ya publicada pero incompatible sigue localizable; su ficha de fallo da
causa, ID, volver a validar y elegir otra. Distinguir exceso de tamaño,
extensión, lectura/integridad y perfil incompatible según evidencia disponible.
Abrir desde lista omite copiar, siempre relee. En espera, progreso indeterminado
con etapa; «Cancelar validación» sólo durante trabajo cancelable.

**R1 · Importar par BIN + metadatos** es una entrada propia junto a Archivo
único. Dos filas «Imagen BIN» y «Metadatos JSON de M‑Flasher», cada una con
Elegir/Cambiar. Revisar asociación, modelo, longitud y sumas antes de confirmar
una sola toma. No asociar por nombre ni confundir metadatos con proyecto.
Discordancia o ZIP ambiguo: identificar el problema y permitir corregir;
nunca degradar a BIN solo sin decisión expresa. Si el proveedor requiere
conexión, explicar la indisponibilidad y permitir elegir un fichero local.

**Origen → Verificar copia** relee imagen y manifiesto aun sin interpretación
musical. Mostrar por separado integridad, referencia, fecha de comprobación y
compatibilidad. «Imagen íntegra · perfil desconocido» admite preservación,
no escucha ni edición. Extraer proyecto desde la copia compatible conserva
procedencia y crea raíz autónoma; si falla, conservar copia y permitir repetir
sin aparato. No suplir un registro ausente con otro antiguo.

**Migrar sin borrar datos.** Al actualizar, conservar ID, primera huella y
procedencia de cada ocasión, incluso con bytes idénticos. Si falta referencia,
registrar «Primera lectura local» con fecha real de migración, nunca de captura.
Reindexar desde las tomas sin sustituir la huella inicial por la observada;
si cambió, mostrar conflicto aunque el nuevo proyecto sea válido. Permitir
nombrar, filtrar por tipo, fecha y estado, y reconstruir colecciones conocidas.

**Origen → Guardar copia privada…** (R2) advierte «Contiene memoria del FM‑1».
Elegir segundo soporte y nombre nuevo, guardar ZIP fuera de la biblioteca y
cotejar manifiesto e imagen por relectura. Sin relectura: «Sin verificar».
Conservar siempre la primera copia. Esta acción nunca figura en Exportar música
ni Compartir. Comprobar la recuperación al reimportar en instalación limpia.

### 2 · Leer como músico — M11, M13

**Cinta de vueltas.** Fijar nombres a la izquierda y compartir desplazamiento
horizontal entre regla y filas. Una columna por entrada de `music.arrangement.parts`
de la revisión, en orden, sin comprimir las vacías. Como en el
[editor de escritorio](../desktop/lib/editor.dart), una capa está incluida
si su ID figura en esa parte **o** falta en `music.arrangement.known_layers`
(inclusión implícita en todas). `SONG.capas_por_parte` del informe es la
**máscara audible**, no la pertenencia almacenada ni prueba de señal. Si sólo
hay informe v1, rotular «Máscara audible», sin inferir inclusiones ni ofrecer
cambios de celda. Seleccionar cabecera cambia parte; tocar
nombre destaca la trayectoria completa de esa capa. La intersección responde
«02 COZY · incluida en 04 · 4 notas en el patrón» o «No incluida en 04».
En consulta la celda es tinta, no interruptor. Anterior/Siguiente junto al contador en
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

**¿Por qué no suena?** Desde el cruce parte/capa abrir una hoja que recorre
modo, notas activas y pasos ocultos, capas habilitadas, pertenencia, Solo,
silencio, volumen y salida. Mostrar valor guardado y causa efectiva juntos:
«Incluida en 04 · fuera por Solo de 01». Distinguir capa sin notas, vuelta
vacía y fallo de salida. «Ir a Mezcla» o a la herramienta responsable abre
Editar en el mismo cruce; volver conserva contexto. Sin capas habilitadas,
explicar el instrumento actual y que sus ataques no pasan por esas máscaras.

### 3 · Escucha → Editar — R3, M15–26

El estudio sustituye la ficha sin abrir otro documento. La placa se reduce
a una franja; la zona central es para una herramienta y el pie queda al alcance
del pulgar. La herramienta inicial sigue el punto de entrada: Arreglo desde
la cinta, Mezcla desde una capa, Notas o Pasos desde el patrón.

```text
 ‹ Escucha     Bruma · r07 local      Historial
 02 COZY       Parte 04/08       LOOP · 120 BPM
 Herramienta: Notas ▾           Lista   −   +
        1:1          1:2          1:3
 Si4    ──────[71]───────────────────────────
 La4    ────────────────────[69]─────────────
 Vel.          77            92
 Inicio 48 · Duración 20         Por valores
 Todas las vueltas                Añadir nota
 Deshacer     Rehacer      Escuchar r07
```

**Herramientas** abre una hoja de destinos con nombre: Ritmo, Notas, Pasos,
Arreglo, Mezcla, Sonido y FX. En tableta, columna de herramientas e inspector
contiguo cuando quepan. En teléfono, tocar un elemento lo enfoca; «Por valores»
abre inspector desplazable con capa, parte, patrón y revisión base, alcance,
campos, Cancelar y Aplicar sobre el teclado. Volver restaura zoom, posición
y foco por herramienta. Nunca confundir cursor de audio con selección.

**Contrato de gesto.** Un dedo desplaza el lienzo; pellizcar amplía alrededor
del punto inicial. Tras un segundo dedo, ignorar toques de edición hasta
levantar ambos. Mover una nota exige entrar en Mover; arrastre con previsualización
o ajuste por valores, luego Aplicar. Potenciómetros y faders capturan arrastre
vertical sólo desde su control, muestran el valor sin taparlo y ofrecen −/+ y
entrada exacta. Un gesto continuo produce una propuesta, nunca escrituras por
fotograma. Confirmar una propuesta válida crea una revisión; cancelar, enfocar,
desplazar o no cambiar el valor, cero. Sin preescucha ficticia del borrador.

#### Ritmo, Notas y Pasos · M15–20

* **Ritmo.** Tempo 40–240 BPM y swing 0–100 por valor. Mostrar nueva duración,
  compás y longitud LOOP de consulta. Ver Notas o Pasos no cambia el patrón:
  el inactivo se inspecciona con «Activar LOOP/STEP» y aviso si está vacío.
  Conservar ambos; swing no desplaza eventos LOOP grabados.
* **Notas · LOOP.** Teclado vertical (Do4 = 60), regla de compás/tiempo/tick
  a 96 ticks por negra, carril de velocidad alineado, zoom −/+/Ajustar.
  Lista por tick y orden original con índice para ataques simultáneos,
  liberaciones sueltas y cruces del límite. Pareja ambigua: trama, candado y
  motivo, sin duración inventada. Hueco → Añadir propone inicio, no inserta.
  Selección → Mover, Por valores o Borrar con resumen previo. Altura 0–127,
  velocidad 1–127, inicio ≥ 0, duración positiva, fin anterior al límite.
  Mostrar ataque y liberación; rechazar solape nuevo de igual altura y capa,
  pareja dudosa, reordenación no admitida o más de 2048 eventos. Error junto
  al campo, sin edición parcial ni cuantización automática.
* **Transponer.** Elegir capa y semitonos. Antes de aplicar mostrar patrón
  activo, notas afectadas incluidas las ocultas y «Todas las vueltas».
  Si una altura sale de 0–127, rechazar el conjunto. Si no hay notas, enlazar
  al otro patrón en consulta. No alterar otras capas ni el otro patrón.
* **Pasos · STEP.** Regla paginada de 16, agrupada por pulso; en estrecho,
  tira desplazable y ocho filas del paso elegido. Alternar Nota/Velocidad.
  Rejilla 1/8, 1/16 o 1/32; 1–128 compases en potencias de dos. Prever
  pedidos frente a efectivos, compases completos hasta 64 pasos y cuántos
  quedarán ocultos. Rayarlos en consulta; ampliar recupera sus acordes.
  Swing sin efecto a 1/32; duración de puerta H1 sólo informativa.
* **Acorde.** Paso 1 es el primer paso; posiciones 1–8 compartidas entre
  todas las capas. Tocar carga valores sin escribir. Elegir capa válida o
  instrumento actual, altura 0–127 y velocidad 1–127. Añadir en hueco,
  Sustituir explícitamente en ocupada o Vaciar con resumen de la nota.
  Con ocho ocupadas, no robar ninguna. Rechazar capa ausente o paso oculto.

#### Arreglo, Mezcla y Sonido · M21–24

* **Arreglo.** SONG independiente de LOOP/STEP. Activar sin partes crea
  una con todas las capas disponibles; desactivar conserva matriz en consulta.
  Mantener 1–16 partes activas. Cabecera selecciona; en edición la celda abre
  «Incluir/Quitar 02 en parte 04». La lista ofrece el mismo control. Al cambiar
  una capa implícita conservar inclusión en las demás columnas. Duplicar
  copia pertenencias, no notas; seleccionar la copia. Mover antes/después
  sigue la parte. Quitar elige siguiente o anterior al final. No quitar la
  última ni duplicar ninguna si ya hay 16. Una parte vacía dura una vuelta.
* **Mezcla.** Canales con número, instrumento, volumen 0–100, Solo y Silencio
  persistentes. Varios Solo posibles. Con capas activas, Solo prevalece sobre
  SONG y SONG sobre silencio; sin SONG, Solo sobre silencio. Etiquetar lo
  anulado «Guardado · sin efecto por …». Solo nunca reescribe pertenencias.
  Fila «Sin capa» sin máscaras. Con capas desactivadas, canales en consulta.
* **Sonido.** Buscar familia y algoritmo por nombre en la paleta del perfil,
  incluido LAVA 9 cuando proceda, sin códigos reservados. Confirmar «Capa 02 ·
  LOOP y STEP · conserva mandos». Identificar por número, no por timbre.
  K1–K4 en orden físico, arco, marca, nombre y valor. Tras confirmar, escuchar
  la revisión; para aislar la capa usar Solo explícito, visible en la entrega.
* **ENV / LFO.** Ataque, caída, sostenimiento y liberación con curva esquemática;
  forma SINE/TRI/RAMP/SQR/STEP/DRIFT, frecuencia, profundidad y destino
  PITCH/K1–4/LEVEL/PAN. **FX de mezcla** separado: identificar banco activo,
  eco, división (1/32, 1/16, 1/8T, 1/8, 3/16, 1/4, 3/8, 1/2), espacio y tono
  centrado en 50. Sin banco, consulta. Mostrar rangos del perfil y rechazar
  valores inválidos sin redondear ni alterar otros bancos.

#### Historial y borradores · M25–26

«Borrador sobre r07» → «Guardando…» → «r08 local». El coordinador contrasta
sesión, generación, ID y huella base y revalida el objetivo, incluidas las
referencias de eventos. Si cambió: bloquear Aplicar, ofrecer Recargar o Guardar
aparte desde la base válida. El núcleo valida la propuesta completa, publica
y relee el nodo privado antes de avanzar el manifiesto activo. Sólo entonces
anunciar guardado. Disco lleno: «No guardado», conservar borrador y cursor
íntegro. No usar la fecha más reciente para elegir una rama tras una caída.

Historial muestra árbol con padre, acción, hora, nombre y revisión activa.
Deshacer vuelve al padre; Rehacer ofrece hijos si hay varios. Abrir r01 y editar
crea rama sin borrar la anterior. «Guardar con nombre» etiqueta esa revisión
local, no entrega un archivo. Tras aplicar o cambiar de nodo, detener audio,
invalidar inicios pendientes, acotar posición, recargar ficha y avisar si
desaparece la selección. Sólo reproducir de nuevo por petición.

Al salir con cambios, incluso al cambiar documento o preparar entrega:
**Aplicar / Descartar / Seguir editando**. Girar conserva campos, teclado
y foco sin confirmar. Tras caída volver al último nodo íntegro confirmado;
ofrecer aparte «Recuperar borrador sobre r07» sólo si se conservó y se valida.
Un borrador o nodo huérfano nunca suplanta una versión guardada con nombre.

### 4 · Sacar la música — R2, M27–32

Exportar fija toma, revisión y huella. Mostrar nombre, ID, modo, SONG, Solo,
duración y destino; MIDI y WAV llevan el arreglo activo completo, nunca el
rango de escucha ni la capa enfocada. Elegir formato actualiza el resumen:

* **MIDI · `cancion.mid`**: tipo 1, 96 PPQ, pistas y ataques de la ABI.
  Sin timbres ni FX H1; tiempos redondeables, posibles colisiones y canales
  reutilizados tras 15 pistas musicales. No prometer reproducción del arpegiador
  ni truncar si no cabe.
* **Proyecto · `proyecto.json`**: para continuar en escritorio. Incluye
  ambos patrones, ajustes H1 y arreglo de esa revisión, sin firmware,
  calibración ni imagen. La ABI v1 conserva campos extra: **bloquear Guardar
  y Compartir JSON ante cualquier campo o extensión no reconocido o sin
  revisar**, también anidado. Explicar el motivo, conservar original sin
  recortar y ofrecer formatos independientes aptos. Reserializar, exigir
  máximo 4 MiB al resultado y reabrir validando esquema y música efectiva.
* **WAV**: mezcla estéreo H1, versión, 44,1 kHz/24 bits, duración, tamaño,
  espacio y límites. Misma ganancia que escucha y sin cola extra. Render por
  bloques aun sin salida de audio; impedir desbordamiento de formato.

**Preparar → verificar → delegar.** Comprobar espacio, escribir temporal
privado, cerrar, releer y validar antes de entregar. Cancelación tardía o
fallo no publica parciales ni recurre a otra revisión. Una vez delegado,
conservar resultado local comprobable si el proveedor no garantiza atomicidad.
Registrar petición y destino antes de salir de la app; doble toque no repite.

* **Guardar…** abre Crear documento en Android o Archivos en iOS. Nombre
  nuevo sin sobrescritura implícita. Distinguir «Cancelado», «Entregado al
  selector · sin verificar», «Verificado por relectura» y «Destino incierto ·
  compruébalo antes de repetir» ante interrupción o escritura dudosa.
* **Compartir…** obligatorio en Android: hoja del sistema, un adjunto con
  tipo correcto y permiso temporal de sólo lectura mediante `FileProvider`.
  Mantenerlo disponible mientras lo requiera el receptor. En iOS usar hoja
  nativa anclada al botón en iPad. Sin permiso a vecinos, ZIP, diagnóstico
  ni rutas internas. No afirmar recepción; cancelar conserva la fuente.

### 5 · Escucha y Dispositivo — R2/R4, M06–09, M12, M14

**Escucha.** La placa muestra motor y versión. Sobre la navegación, tiempo
actual/total, posición ajustable, Inicio, Reproducir/Pausa y Detener. Al salir,
minirreproductor con título, estado, pausa y detener; tocar título regresa. Cursor de
audio independiente del borde de selección. «Escuchar desde parte 04» exige
límites temporales del motor. Repetir entre dos marcas ordenadas dentro de la
duración o quitarlas; ofrecer entrada de tiempo además de arrastre. No cambia
SONG ni lo exportado. No sustituir H1 por otro motor ante fallo.

**Dispositivo.** Elegir par de puertos → permiso del sistema cuando proceda →
consultar identidad y capacidades → alcance privado «Copia + proyecto» o
«Sólo copia» → leer → verificar → publicar ZIP → reabrir → convertir.
Dirección visible «FM‑1 → teléfono». Comprobar anfitrión, alimentación y
espacio. Enumerar sin transmitir; consultar sólo el par elegido, versión,
perfil y mapa. Sin identidad suficiente o G1 compatible ofrecer Importar o
Primera copia. Avisar que se lee lo persistido, RAM
incierta. Ambigüedad: aislar equipo; ocupado: esperar autoguardado. Mostrar
bytes sólo si medidos. Cancelar lectura espera liberación o caducidad; durante
publicación no cancelar ese archivo. Tras publicar, permitir omitir proyecto.
**El 100 % leído no es éxito.** Exigir sesión concedida y coincidente,
4096 páginas en orden sin duplicados, longitud exacta de 1 MiB, CRC válido
y ACK final de cierre antes de publicar ZIP. Sin ACK no hay copia válida:
esperar liberación o caducidad. Reabrir ZIP y cotejar imagen y huellas con
el manifiesto antes de anunciar éxito o convertir. Para dos lecturas
independientes comparar imágenes, no contenedores; conservar ambas ocasiones
y marcar discrepancia si difieren.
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

La vista proyecta biblioteca, sesión e historial. El [registro v1](../mobile/lib/session.dart)
guarda sólo etapa, toma y huella. En R1 la placa «Sesión» identifica toma,
revisión activa si existe, validación y tarea; se abre desde cualquier destino
para consultar etapa, destino, avisos pendientes y acciones de recuperación.
En R3 distingue revisión local, versión con nombre y borrador. Sin documento
validado muestra «Sin toma abierta» o «Revalidando…», nunca datos anteriores.

| Estado propietario | Transición y garantía |
|---|---|
| Documento | ID de ocasión y huella de origen separados de sesión, revisión y huella efectiva. Comprobar antes y después; publicar selección sólo al confirmar sesión. Un candidato fallido no desplaza al activo. Resumen y formatos se resuelven por revisión; un error MIDI no bloquea ficha, audio ni guardado local. |
| Navegación | Ruta, búsqueda, desplazamiento, parte, capa por ID y vista lista/cinta son locales. Conservar al rotar o abrir hoja. Nueva toma: primera parte disponible, sin capa destacada. Restaurar selección sólo si coincide documento y sigue siendo válida. |
| Tarea | Registrar petición, generación, etapa, toma, sesión, revisión, huellas, formato, destino y artefacto si existe antes de invocar al sistema. Una operación por recurso, sin doble toque ni segunda sesión USB. Cancelar → «Cancelando…» hasta cierre efectivo. Rechazar resultados de otra petición, sesión, generación o revisión. |
| Ciclo de vida | Al ocultarse invalidar resultado en memoria y cancelar trabajo nativo. Si el selector responde antes de `resumed`, esperar primer plano. Reenumerar archivos privados, resolver ID sólo en esa lista, cotejar huella y revalidar. Nunca confiar en una ruta o validación guardada. |
| Interrupción | Importando: buscar copia privada antes de repetir. Validando: volver a abrir. USB: reconciliar lo publicado, retirar sólo temporales propios abandonados, exigir nueva elección y permiso. Guardar o compartir interrumpido: aviso de destino incierto ligado a la petición de A, visible aun abriendo B y reiniciando hasta pulsar Entendido. Bloquear nueva entrega hasta reconocerlo; nunca reenviar. Registro ilegible, toma ausente o alterada: volver a Biblioteca, sin exportar datos antiguos. |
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
  interceptar campos ni activar atajos bajo una hoja. Escape cancela el gesto
  o sale con protección del borrador. Ninguna acción exige mantener pulsado, deslizar
  o distinguir un color.

## Aceptación antes de publicar

| Prueba | Resultado observable |
|---|---|
| M01–05, M10 · Actualizar sin borrar en modo avión | Migrar tomas homónimas. Alterar A con otro JSON válido, abrir B, detectar cambio en A tras reindexar. Rechazar par discordante; verificar y trasladar una imagen íntegra no interpretable. |
| M02, M11, M27–29 · `prueba.bin` de [Android](ANDROID.md) | LOOP, 120 BPM, 4/4, 0,50 s, un ataque, dos pistas, imagen sin referencia. En la versión ensayada MIDI 71 bytes y JSON 59 517; cotejar con escritorio y reimportar. |
| M11–14, M21–22 · 16 partes, una vacía, capa implícita | Cambiar una celda mantiene las otras 15. Solo cambia máscara audible pero no cinta; diagnóstico enlaza al ajuste. Detener durante preparación, llamada o cambio de salida impiden arranque tardío. |
| M15–18, M23–25 · Ensayo musical de los casos móviles | De 56 ataques LOOP y 329 SONG, añadir en capa 1 tick 48 altura 71 duración 20 velocidad 77 → 337 MIDI. Cambiar timbre, comparar PCM con banco C. Deshacer ambos restaura MIDI y PCM. Rechazar 241 BPM y transposición fuera de rango sin revisión. |
| M19–20 · 7/8 a 1/32, 128 compases pedidos | Dos efectivos y 56 pasos, swing inactivo. Ocultar y recuperar acorde 56; rechazar novena posición. A 1/8, un compás, swing 100 y dos vueltas: 704,64 ticks → 705 MIDI. |
| M25–26, M31 · Bifurcar en r01, girar y matar proceso | Conservar foco y borrador al girar. Interrumpir antes y después de publicar manifiesto; recuperar última revisión íntegra y ramas, nunca autoiniciar audio o USB. Simular disco lleno y propuesta caducada. |
| M27–32 · Entregar a aplicación de prueba Android | Bloquear JSON con extra desconocido o superior a 4 MiB reserializado. Para cada formato apto, un único adjunto legible, cero datos protegidos. Interrumpir selector de A, abrir B y reiniciar: aviso de A hasta reconocimiento y cero reenvíos. |
| M12–14, M30 · A→B→A con fallo y cancelación de B | PCM idéntico en misma arquitectura y configuración. Reabrir WAV sin salida física; registrar diferencias entre arquitecturas. |
| M33–35 · 320 dp, 360×800, paisaje, división y 840×600; texto al 200 % | Con teclado visible, alto contraste y movimiento reducido: importar, corregir nota, crear acorde, mover parte y exportar con TalkBack, VoiceOver y teclado externo sin arrastre. Foco restaurado, cero cambios accidentales. Repetir captura con lector. |
| M06–09 · Placa de prueba | CRC inválido, página duplicada, longitud incorrecta, pérdida del ACK al 100 % o permiso revocado: sin copia nueva válida. Conversión fallida tras cotejo: ZIP reutilizable. Antes de habilitar, comprobar nueva lectura y autoguardado tras reinicio. |

Registrar por plataforma versión, dispositivo, capacidades y evidencia de cada
recorrido. Probar widgets y árbol semántico con datos controlados; comprobar
selectores, interrupciones, lector y gestos en Android e iOS reales. Una
captura del emulador no certifica el retorno de Archivos ni el audio físico.
