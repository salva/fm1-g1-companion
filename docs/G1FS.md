# G1FS v1 — almacenamiento del FM‑1

Propuesta de diseño, 20-12-2026. No es el formato instalado en G1 0.1.0.
El ejecutable sigue en su región XIP, con el arranque y el actualizador de
fm1-base. G1FS gestiona datos. No necesita kernel, PIC ni ejecutables móviles.

## Decisión

Un único almacén de ficheros de tamaño variable sobre NOR. Cada versión se
publica con **una página final**. La ubicación física de esa página cambia
con cada escritura. El directorio, el espacio libre y las referencias se
reconstruyen en RAM al montar; no hay FAT, superbloque, índice de canciones,
puntero al último guardado ni contador global que haya que borrar una y otra vez.

La unidad de programación será una página de 256 B; la de reciclaje, un sector
de 4096 B. Los datos se escriben una sola vez por página entre borrados. Se
permite reunir páginas dispersas, incluso de ventanas físicas diferentes.
Eliminar un fichero no desplaza los siguientes.

El acceso normal es leer, sustituir, duplicar y borrar objetos completos.
Esto permite un formato pequeño y especializado frente a implementar rutas,
escrituras aleatorias, permisos POSIX o transacciones generales. El almacén
`APP_STORE_POOL` de fm1-base resuelve objetos de hasta 3840 B, pero no la
publicación conjunta de sus partes. LittleFS sería la referencia a comparar
en simulación si el coste de mantener el formato propio no compensa.

## 1. Propiedad de la flash

Intervalos semiabiertos, direcciones físicas. La lista blanca es parte del
firmware, nunca se obtiene de un fichero ni de una petición USB. La pertenencia
al volumen es por sector completo. No calcular una única dirección base más
un desplazamiento que pueda atravesar un hueco.

| Intervalo | Sectores | Uso y condición |
|---|---:|---|
| `00000–93000` | 147 | Fuera: cabeceras, arranque, aplicación y SDK |
| `93000–97000` | 4 | XDATA0, opcional tras verificar actualización |
| `97000–C8000` | 49 | Candidato inicial; comprobar contenido antes de inicializar |
| `C8000–DC000` | 20 | Registro circular H1; solo después de migrar y retirar su escritor |
| `DC000–DE000` | 2 | Fuera: calibración del panel |
| `DE000–E0000` | 2 | Antiguo bucle; solo tras migración y retirada de `OBJ_LOOP` |
| `E0000–E5000` | 5 | Fuera: actualización, diagnóstico y recuperación |
| `E5000–FC000` | 23 | XDATA1, opcional tras verificar actualización, SDK y datos previos |
| `FC000–FE000` | 2 | Estado A/B; solo tras migrar, retirar `OBJ_STATE` y habilitar XDATA2 |
| `FE000–FF000` | 1 | XDATA2 opcional, verificar propietario y configuración |
| `FF000–100000` | 1 | Fuera: datos de fábrica |

El máximo físico condicional es 101 sectores (404 KiB), **no** el espacio
disponible para canciones. Cada perfil de mapa tiene un ID estable. Los índices
de sector son `offset >> 12`, no ordinales que cambien al ampliar el volumen.
En v1, dejar la página 15 entera a `FF` en **todos** los sectores. Sacrifica
capacidad a cambio de una sola geometría y protege el área que el cargador
examina en XDATA0/1 (`0xF00..0xF07` en particular); ni siquiera el relleno
puede simular un registro de actualización.

Base comprobada: [plat.h](../repos/h1/base/include/plat.h),
[plat_fm1.c](../repos/h1/base/device/plat_fm1.c),
[ldr_core.c](../repos/h1/base/bsp/loader/ldr_core.c),
[app.h](../repos/h1/app/app.h) y [app.c](../repos/h1/app/app.c).
Un paquete con `res.bin` podría escribir en la zona de datos: rechazar
solapamientos en el empaquetador y en el flujo de instalación compatible.
Ni volver a H1 ni instalar otro firmware garantiza conservar G1FS.

## 2. Qué se guarda

Directorio plano de hasta 64 claves de 16 bits, expuesto con nombres legibles
en el Companion. La clase y el número forman la clave. Los números son
identidades, no particiones de tamaño fijo. El perfil reserva claves de
sistema aparte de las 32 de proyecto; ningún alta de usuario puede agotarlas.

| Nombre lógico | Contenido | Política |
|---|---|---|
| `work/current` | Pieza activa: pistas, notas, sonidos y secuencia de selecciones SONG | Autoguardado por cambios; copia independiente de los proyectos |
| `songs/01…32` | Mismo formato musical que `work/current`, título y resumen | Guardado explícito; no se modifica al tocar |
| `system/settings`, `presets/*` | Preferencias globales y bancos de ajustes | Agrupar cambios; no guardar posiciones transitorias |
| `samples/*`, `resources/*` | Bancos, fuentes y gráficos que sean datos | Solo instalación explícita, lectura normal; sin writes por uso |

Una canción contiene todo su estado musical en una única raíz. Los cambios
globales como el volumen máximo o el canal MIDI no se restauran al abrirla.
La precarga de otra canción se valida completa antes de sustituir el trabajo;
si hay cambios pendientes, confirmar primero. Duplicar o guardar como puede
compartir fragmentos inmutables: borrar el original no borra los de la copia.
Ningún fichero necesita una fecha de último acceso persistente.

Los recursos del ejecutable actual siguen siendo válidos. Extraerlos a G1FS
solo compensa cuando se necesita espacio para código: **no** amplía la zona de
datos. Actualizar un banco como una unidad independiente, con versión de
formato declarada y recurso mínimo de reserva en el ejecutable. Nada crítico
para montar o recuperar el volumen depende de un fichero. No se garantiza
atomicidad entre bancos; si deben cambiar juntos, empaquetarlos en un fichero
dentro del límite o mantenerlos en el ejecutable.

## 3. Formato físico propuesto

Enteros little-endian, serialización explícita sin volcar estructuras C.
CRC‑32/ISO-HDLC como zlib. Bytes sin usar a `FF`. CRC sobre los 256 B
poniendo a cero el campo del propio CRC. Rechazar versión, longitudes,
identificadores o combinaciones desconocidas antes de usarlos.

| Página | Contenido |
|---|---|
| 0 | Cabecera del sector: magia `G1FS`, versión, perfil, ID de volumen de 64 bits, sector físico, época de apertura de 64 bits, estimación de borrados de 32 bits, CRC |
| 1…14 | Registros independientes `DATA`, `ROOT`, `DELETE` o `RECLAIM` |
| 15 | Siempre borrada, fuera del asignador |

Registros: 24 B de cabecera y 232 B útiles. Cabecera: magia `G1PG` (4),
tipo (1), versión (1), longitud útil (2), ID lógico (8), ordinal (2),
clave (2; `FFFF` para `DATA` compartible), CRC (4). Incluir además el ID de
volumen como prefijo virtual del CRC de registros. No hay bits de «válido»
que requieran volver a programar la página.

- ID nuevo = siguiente entero de 64 bits del volumen. En RAM, empezar por
  uno más que el máximo de los IDs válidos, incluidos los copiados, huérfanos
  y referenciados, y las épocas de cabecera. La apertura de un sector toma
  también un número de esa secuencia. Nunca reciclar el sector que contiene
  el máximo sin publicar antes un `RECLAIM` mayor en otro sector. Al
  desbordar, solo lectura. No hay contador físico que actualizar por alta.
- `DATA`: una cadena lógica de 1–8 páginas comparte ID y lleva ordinal
  consecutivo desde cero. El ID nace en su primera página; la última puede
  ser parcial. Se permite que una cadena cruce sectores. La identidad de la
  página es `(ID, ordinal)`, nunca su dirección actual.
- `ROOT`: ID propio que ordena las versiones de su clave. Hasta 64 B de
  metadatos (versión del formato de aplicación, longitud total, CRC del
  contenido lógico, número de fragmentos, resumen y nombre corto UTF‑8)
  y hasta 15 descriptores de 11 B: ID de fragmento (8), longitud lógica
  (2), número de páginas (1). Sin selector de códec. Tamaño almacenado por
  suma de longitudes de páginas. Modo en línea de hasta 168 B solo para
  ajustes sin compresión. `DELETE`: ID nuevo y clave, sin datos.
- El máximo físico por fragmento es 1856 B. Para clases comprimidas limitar
  la entrada a 1640 B y exigir que el compresor elegido garantice una salida
  de hasta 1856 B, incluidos relleno y terminación (§7). Para las demás,
  admitir 1856 B de entrada. Limitar el formato musical a **24 KiB sin
  comprimir**: 15 fragmentos densos, el último de 1616 B. Validar estos
  límites antes de congelar el formato. Dividir recursos mayores por banco
  o instrumento en el ordenador antes de subirlos.

**Orden de publicación:** un solo escritor. Consumir las páginas de cada
sector en orden ascendente. Los ID no dependen de la dirección ni de cuándo
se preparó el sector. No intercalar dos transacciones. El recolector
conserva ID, ordinal, bytes y CRC; no crea
una versión musical. Dos copias válidas de una identidad deben ser idénticas;
si no, montar en solo lectura y conservar la imagen.

## 4. Montaje y operaciones

1. Recorrer la lista blanca sin escribir. Comprobar cabeceras, perfil,
   volumen, ubicación y CRC. Un sector borrado no es una orden de formatear.
   Si hay formato desconocido, mezcla de volúmenes o migración incierta,
   no iniciar recolección. Solo la inicialización explícita crea un volumen.
2. Recorrer todas las páginas admitidas, incluso después de una dañada.
   Ignorar registros incompletos; sellar el resto de una cola sospechosa
   hasta reciclarla. Una página a `FF` tras un corte indeterminado no se
   reprograma si no se puede acreditar que quedó virgen.
3. Por clave elegir la publicación válida de ID mayor, independientemente de
   la posición física. `DELETE` oculta todas las anteriores. Para `ROOT`,
   validar clase, límites, ordinales, suma de tamaños, descompresión acotada
   y CRC lógico. Si una raíz publicada íntegra ha perdido datos, señalar
   corrupción, congelar las escrituras y ofrecer rescatar una versión
   verificable anterior al usuario; nunca recuperar cruzando un borrado.
4. Marcar raíces ganadoras y todas sus páginas alcanzables, incluidas las
   compartidas. Una copia por identidad basta. Conservar la última lápida
   hasta haber comprobado que no queda ninguna raíz anterior de esa clave
   en ningún sector, incluidas copias y sectores en recuperación. Los
   huérfanos de una escritura cancelada son basura, no canciones.

**Sustituir:** congelar la generación de RAM, prever el coste, reutilizar
fragmentos iguales por comparación exacta, programar los nuevos y releerlos.
Comprobar el flujo lógico y que la generación no ha cambiado. Escribir la
raíz al final en una sola página, releer y validar. Solo entonces cambiar el
índice de RAM, responder `SAVED` y dejar de proteger la versión anterior.
Si el resultado de la última escritura es incierto, remontar antes de
reintentar. Antes de la raíz válida gana la anterior; después gana la nueva,
aunque se pierda la respuesta USB. Un CRC detecta errores, no los corrige.

**Borrar:** publicar y verificar `DELETE`. Liberación lógica inmediata; la
recuperación física se difiere. **Renombrar:** solo una nueva raíz. **Leer
o listar:** cero escrituras. **Guardar sin cambios:** cero escrituras. Un
fallo de programación no permite reutilizar esa página hasta borrar el sector.

## 5. Desgaste: cómo evitar sectores calientes

El presupuesto se mide en **borrados por sector físico**, no en llamadas a
guardar. Importan tanto el máximo individual como el total. No sirve repartir
los borrados si se multiplica el número de escrituras.

### Asignación y reciclaje

- Un registro secuencial común para todos los cambios. Llenar el sector
  abierto antes de abrir otro. No dedicar sectores permanentes a ajustes,
  autoguardado, directorio, borrados o estadísticas. Para elegir entre
  sectores preparados, tomar el de menor desgaste; desempatar recorriendo
  circularmente desde la última apertura persistida, no desde el sector cero.
- `E[s]` es el número estimado de borrados de G1FS del sector `s`. Al
  reciclar, borrar, verificar los 4096 B y programar inmediatamente su nueva
  cabecera con `E[s]+1` y época nueva. Esa cabecera se escribe una vez por
  ciclo. Un sector preparado ya tiene cabecera y 14 páginas libres; no
  confundirlo con uno sin inicializar. No escribir estadísticas por nota,
  montaje o lectura. El desgaste previo a G1FS es desconocido.
- Durante la recolección, elegir primero sectores sin páginas vivas. Después
  preferir pocos registros vivos entre sectores de desgaste parecido.
  Propuesta de puntuación a minimizar: `vivas + min(28, (E[s]-Emin)/4)`
  con división entera, entre víctimas con basura. Excluir el sector activo,
  lectores fijados y escrituras en curso.
  No hacer recolección si hay espacio suficiente salvo nivelación estática.
- Copiar únicamente registros aún necesarios a otras páginas, verificar
  cada copia y reconstruir las referencias antes del borrado. Las copias
  interrumpidas se deduplican por identidad, no por el sector más reciente.
  Antes de borrar, comprobar que el volumen **sin la víctima** monta con las
  mismas publicaciones, incluidas lápidas. Contando la intención de borrado,
  una víctima con `k` páginas vivas recupera `13-k` páginas netas; elegir
  `k ≤ 12` para ganar espacio. No mover recursos fijados por audio.
- **Nivelación estática:** si `max(E)-min(E) > 32`, mover en reposo datos
  fríos del sector menos gastado a un sector preparado muy gastado. Así se
  libera el menos gastado para cambios frecuentes. Como punto de partida,
  máximo un traslado por 16 reciclajes normales, con histéresis hasta una
  diferencia de 16. No mover por cada arranque. Calcular la cadencia por
  la suma de `E` módulo 16, sin contador caliente. Un traslado con 14 páginas
  vivas cuesta una página neta: exigir ese margen extra además de reservas.
  Medir y ajustar estos umbrales.

### Cortes durante un borrado

Solo puede haber un reciclaje en vuelo. Nunca se borra una víctima antes de
tener fuera de ella todos sus datos vivos. Para distinguir un borrado
interrumpido de una pérdida de cabecera arbitraria, escribir antes una página
de control `RECLAIM` en **otro** sector, con ID nuevo, víctima, época vieja,
`E` siguiente y época reservada para la nueva cabecera. La página más reciente
de este tipo está viva hasta verificar la cabecera de destino; la cabecera con
época igual o superior la deja obsoleta. No reciclar su sector mientras esté
pendiente. Solo iniciar si hay sitio para copias y control. No se necesita un
registro de fin ni un sector de diario reservado.

Al montar, resolver primero la intención pendiente. Con cabecera original
intacta se puede repetir la operación tras validar las copias. Con cabecera
rota o borrado parcial, aislar la víctima y verificar el volumen restante
antes de terminar el reciclaje. Con sector ya borrado, escribir solo la
cabecera. Sin intención válida, una cabecera rota es avería, no espacio
libre. Un reintento físico puede causar desgaste adicional: actualizar la
estimación mediante nueva intención antes de repetir un borrado; limitar
reintentos y pasar a solo lectura ante fallos persistentes. No borrar al
montar automáticamente si no se puede demostrar la seguridad del reciclaje.

### Evitar escrituras innecesarias

- Cancelar cambios que vuelvan al estado persistido. El reloj, cursor,
  animaciones, posición de transporte, LED y medidores nunca ensucian la pieza.
- Agrupar una serie de giros o notas. Propuesta inicial: esperar 2 s desde
  la última edición, máximo 15 s de cambios continuos si se dispone de una
  instantánea coherente y margen de audio. Al cerrar una toma o parar,
  solicitar guardado prioritario. Mostrar `PENDIENTE` hasta confirmar.
- Serializar pistas y SONG en orden estable. Intentar que ediciones locales
  afecten a pocos fragmentos; una edición de título no reescribe notas.
  No escribir una versión completa por cada paso ni persistir el historial
  de deshacer. Si una edición cambia todo el empaquetado, medir y corregir
  esa amplificación antes de optimizar el códec.

## 6. Capacidad, reservas y progreso

| Perfil | Sectores | Páginas de registro | Techo de datos antes de raíces y reservas |
|---|---:|---:|---:|
| Inicial de laboratorio | 49 | 686 | 159 152 B |
| Todas las ventanas validadas | 101 | 1414 | 328 048 B |

Cada raíz, lápida, intención y cola incompleta reduce el espacio útil. No
anunciar el techo como espacio de usuario. Para el dimensionamiento, reservar
**dos sectores preparados** para reciclaje y **121 páginas programables**
para sustituir `work/current` en el peor caso, además de su copia vigente.
Son reservas lógicas rotatorias. Aunque la compresión aumente el tamaño,
una canción de 24 KiB ocupa como máximo `15 × 8 + 1 = 121` páginas.
Si el serializador deja huecos, reagrupar antes de superar 15 fragmentos.

El margen de GC tiene que sobrevivir también a la fragmentación: dejar al
menos **4 páginas no vivas por sector en promedio** (ocupación viva máxima
`10*N` páginas, contando raíces, lápidas y un trabajo completo de 121 páginas,
aunque hoy sea pequeño). Es un límite inicial conservador, no una prueba
de latencia. Con todos los sectores utilizables, el presupuesto para el resto
es `10*N - 121`: 369 o 889 páginas, respectivamente, antes de descontar
ajustes, recursos y sus raíces. Confirmar progreso con simulación adversaria.

Antes de una operación ordinaria comprobar **ambas** condiciones:

1. El estado final respeta la cuota viva, incluso si hay fragmentos compartidos
   que el reemplazo deja referenciados por otro fichero.
2. Hay páginas realmente preparadas para todos los registros nuevos, sin
   descontar todavía los viejos, y siguen disponibles las dos reservas.
   `work/current` puede gastar su reserva, nunca la de GC. Reponerla antes de
   permitir otra escritura de biblioteca. Reservar espacio de control para
   poder borrar aun con biblioteca llena (una página y su lápida en la cuota).

Si falta espacio físico, ejecutar GC en reposo **antes** de empezar; si no
puede progresar, devolver `NEED_IDLE` o `NO_SPACE` sin modificar la pieza.
Limitar también el tamaño de una instalación de recursos. Informar por separado
de páginas disponibles ahora, recuperables y reservadas. No prometer un número
fijo de canciones. Recalcular tras cortes, sectores retirados y cambios de mapa.

## 7. Compresión y tiempo real

La clase de la clave determina la representación, tanto en el firmware como
en el Companion. La política forma parte de la versión del formato:

| Clase | Compresión de G1FS |
|---|---|
| `work/current`, `songs/*`, `presets/*`, `resources/*` | Siempre, con el mismo compresor sin pérdidas |
| `system/settings` | Nunca |
| `samples/*` | Nunca: conservar exactamente los bytes subidos |
| Metadatos de G1FS | Nunca |

Un algoritmo y un conjunto de parámetros para todo G1FS v1, pendientes de
elegir antes de publicar el formato. La API no acepta opciones de compresión.
No decidir por tamaño, ahorro, tiempo disponible ni contenido. Si el
compresor falla, abortar la escritura conservando la versión anterior;
no guardar en crudo como alternativa. Cambiar la política o el algoritmo
requiere otra versión del formato. Solo compartir fragmentos entre clases
de representación compatible; el GC copia los bytes sin recodificarlos.

Comprimir cada fragmento de las clases indicadas de forma independiente
para conservar las actualizaciones parciales. Probar la cota de expansión
del algoritmo incluso para datos incompresibles: por ejemplo, 9 bits por
literal para 1640 B son 1845 B antes de cualquier sobrecoste adicional.
Si la cota completa no cabe, revisar geometría y reservas antes de fijar v1.
La descompresión debe producir exactamente la longitud lógica declarada.

- El ordenador codifica el audio **antes de la subida**. El Companion
  publica el banco ya comprimido; G1FS lo almacena y devuelve byte por byte.
  Su CRC lógico se calcula sobre el banco recibido, no sobre PCM. Solo el
  motor de sonido decodifica las muestras al reproducirlas. Su formato y
  su estado de bucle pertenecen al banco, no al sistema de ficheros. Para
  audio, fijar los bancos al preparar el instrumento y construir una tabla
  RAM de páginas físicas por desplazamiento lógico. Datos del banco densos,
  acceso acotado al cruzar 232 B. Ninguna búsqueda de directorio, asignación,
  CRC de fichero ni descompresión general en la interrupción. Liberar los
  bancos cuando no haya voces ni lectores; si el coste de lectura fragmentada
  afecta a la polifonía, mantener las muestras en XIP del ejecutable.
- `plat_data_erase` silencia el audio; H1 estima unos 17 ms por sector.
  **Nunca borrar durante reproducción, grabación, notas o colas audibles.**
  En reposo, un borrado por turno y volver a comprobar el transporte. No
  garantizar arranque instantáneo de una nota durante un borrado ya iniciado.
- Una programación también detiene temporalmente accesos a flash. Partir
  el trabajo en pasos de una página desde el bucle principal, con origen
  en RAM, y releer. Inicialmente escribir solo en silencio; habilitar
  autoguardado en reproducción únicamente si las mediciones de ambas memorias
  lo permiten. Si se agota el margen, conservar cambios en RAM y señalarlos.
  Un corte puede perder **ediciones pendientes**, nunca debe mezclar versiones.

## 8. API y presupuesto de implementación

```text
mount(profile, read_only)    list / stat(key)        space()
open(key) -> reader         read(reader, off, n)     close(reader)
begin(key, expected_id)     append(fragment)         commit / abort
clone(src, dst)             remove(key, expected_id)
pin(key) / unpin(key)       service(audio_state)     health()
```

`expected_id` evita sobrescribir desde una lista obsoleta. Una sola operación
de escritura por vez, con reserva previa; ninguna copia de GC simultánea.
Un lector fija su versión hasta cerrar. Limitar lectores y contabilizar
versiones fijadas en el cálculo de páginas vivas. `health()` expone en lectura
los borrados por sector, mínimo, mediana, máximo, bytes útiles y escritos,
copias de GC, fallos y guardados pendientes. Métricas de sesión en RAM.

Objetivo a medir: índice de 64 pares clave/página, mapas de 14 bits por
sector, época/desgaste por sector, una página de E/S y un fragmento de trabajo.
Resolver ID por barrido al abrir, no mantener 1414 IDs de 64 bits en RAM.
Presupuestar por separado códec, tablas fijadas y pila. Medir RAM máxima,
tiempo de montaje y tamaño enlazado frente al margen actual de 21 728 B de
aplicación. No asumir que cabe hasta enlazar en la toolchain real.

## 9. Migración, Companion y pruebas de aceptación

1. Construir primero el emulador NOR sobre imágenes sintéticas de 1 MiB y
   un lector independiente en el Companion. Un mapa nuevo requiere identidad
   y versión nuevas. [G1 v1](flash.md) sigue siendo de solo lectura; no
   reutilizar su tabla de restauración para escribir en G1FS.
2. Antes de migrar, conservar un volcado completo verificado. Solo inicializar
   sectores con propiedad confirmada. Importar trabajo H1, SONG y preferencias
   en la zona inicial sin tocar originales. Verificar de nuevo tras reiniciar
   y comparar musicalmente con la extracción previa. Ampliar por perfiles
   explícitos, con migración reanudable y sin dos escritores sobre un sector.
   El perfil inicial sigue siendo la autoridad hasta publicar el nuevo mapa;
   no cambiar el perfil de cabeceras antiguas en sitio. Una ampliación requiere
   compatibilidad explícita con cabeceras de su perfil predecesor y una raíz
   de sistema de activación en el mapa anterior. Sin ella no usar la ampliación.
3. Congelar escrituras y GC durante un volcado USB. El Companion lista,
   verifica y extrae proyectos a partir del volcado. Futuras escrituras por
   clave y versión, con la misma reserva y publicación que el panel.
4. Simular corte en cada programación (incluida raíz/lápida/intención),
   borrado parcial, verificación y apertura de sector. Tras remontar dos veces,
   exigir estado previo o nuevo íntegro, ninguna resurrección, ninguna
   mezcla de pistas y SONG y ningún cambio en sectores ajenos. Probar también
   duplicados, CRC incorrecto, soporte desconocido y fallo al recuperar GC.
5. Ensayar 100 000 ediciones agrupadas de la misma pista y del mismo ajuste,
   con 80 % de la cuota ocupada por datos fríos, reinicios frecuentes, guardados
   máximos alternos, borrados y duplicados. Registrar histograma físico, peor
   sector, amplificación y progreso. Objetivo inicial, tras al menos 100
   borrados medios por sector elegible: máximo ≤ 1,5 veces la media; investigar
   también sectores nunca reciclados. Sin escrituras al montar, listar o
   reproducir un volumen sano. No inferir años de vida sin especificaciones
   de resistencia y carga medida.
6. En Puya P25Q80 y UC25HQ80, medir cortes de audio, tiempos de página y
   borrado, y actualización normal/interrumpida con patrones centinela en
   cada ventana. Activar solo perfiles que superen estas pruebas.
