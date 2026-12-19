# FM‑1 H1 Companion — Requisitos funcionales

Documento vivo. Los identificadores `RF` son estables para poder referenciarlos
desde tareas y pruebas. Los requisitos describen el producto objetivo; el
[README](../README.md) documenta las funciones disponibles hoy.

## Objetivo y alcance

Gestionar y conservar en el ordenador la música creada en un M‑VAVE FM‑1 con
firmware H1. La prioridad es poder guardar una copia íntegra antes de modificar
el dispositivo y aprovecharla aunque este ya no esté disponible.

La primera interfaz será una CLI para Linux. El producto será local y
multiplataforma. Toda comunicación directa del Companion con el FM‑1 se
realizará por USB‑MIDI. Importar copias de otras herramientas es una
operación local.

## 1. Inspección y conservación — prioridad inicial

| ID | Requisito |
|---|---|
| RF-01 | El usuario podrá enumerar los puertos MIDI, elegir el FM‑1 y consultar las operaciones que admite. Si la selección es ambigua, la aplicación pedirá precisarla. |
| RF-02 | El Companion descargará toda la zona de datos, incluido el estado A/B, antes de interpretarla. G1 v1 transfiere la flash completa como copia privada, incluidos los bytes desconocidos. |
| RF-03 | La imagen deberá representar un estado coherente de la flash. El firmware coordinará la lectura con el autoguardado. La aplicación distinguirá los datos persistidos de los cambios pendientes en memoria. |
| RF-04 | El Companion verificará la integridad y la longitud de la transferencia antes de dar la copia por válida. Ante desconexión, cancelación o corrupción, informará del fallo y conservará las copias anteriores. |
| RF-05 | El usuario podrá guardar sucesivas copias sin sobrescribir las anteriores por defecto. Podrá identificar la fecha de captura, el dispositivo, la versión de H1 cuando esté disponible y el mapa de almacenamiento correspondiente. |
| RF-06 | Con versiones de H1 que solo permitan exportar el bucle activo, el usuario podrá conservar la respuesta SysEx original. La CLI indicará que es una copia parcial y no una imagen de flash. |

## 2. Gestión local de canciones

| ID | Requisito |
|---|---|
| RF-07 | Sin conectar el FM‑1, el usuario podrá abrir una imagen y consultar la canción que seleccionaría el aparato al arrancar. |
| RF-08 | El usuario podrá extraer la canción vigente. El Companion indicará qué elementos faltan, sin presentar registros parciales como canciones completas. |
| RF-09 | El usuario podrá consultar tempo, compás, duración, notas, capas, instrumentos, patrones STEP, arreglo SONG y ajustes de sonido cuando estén disponibles en la copia. |
| RF-10 | El usuario podrá organizar canciones, copias guardadas en distintos momentos y ediciones locales. Los registros residuales del almacenamiento circular no son versiones de biblioteca. La extracción y la edición conservarán intacta la imagen original. |
| RF-11 | Si el formato de H1 es desconocido, el Companion permitirá conservar la imagen sin interpretarla e indicará qué operaciones no están disponibles. |
| RF-19 | El usuario podrá importar sin conexión imágenes de M‑Flasher, comprobarlas con el JSON asociado cuando exista y distinguir procedencia, integridad y compatibilidad musical. |
| RF-22 | En una operación se podrá conservar el volcado y convertir la canción vigente a un proyecto abierto y autónomo, sin firmware ni datos de fábrica. La copia sobrevivirá a errores de conversión. El proyecto podrá intercambiar notas por MIDI estándar. |
| RF-23 | La reproducción y exportación usarán las ediciones del proyecto. Se informará de los límites de cada destino, sin truncar ni sustituir por la versión original. |

## 3. Restauración en el FM‑1

| ID | Requisito |
|---|---|
| RF-12 | El usuario podrá restaurar los datos de usuario de una imagen compatible o cargar una canción de su biblioteca. Antes de escribir, podrá consultar qué datos se sustituirán. |
| RF-13 | El firmware será la autoridad sobre los permisos de borrado y escritura. Rechazará íntegramente cualquier operación que afecte a una zona no autorizada, incluidas la calibración, el cargador de arranque y el propio firmware. |
| RF-14 | El servicio de transferencia del firmware tratará el contenido como bytes opacos. Corresponderá al Companion interpretar y preparar los datos de H1 y comprobar su compatibilidad antes de restaurarlos. |
| RF-15 | El Companion verificará por relectura los datos restaurados e informará de cualquier discrepancia o interrupción. El autoguardado no deberá sobrescribir la restauración con el estado anterior en RAM. |

El [diseño de transferencia de flash](flash.md) detalla las regiones y los
límites de acceso. Una imagen completa de lectura no otorga permiso para
reescribir toda la flash.

## 4. Reproducción y exportación

| ID | Requisito |
|---|---|
| RF-16 | El usuario podrá escuchar una canción localmente sin conectar el instrumento. La aplicación distinguirá una preescucha con sonidos genéricos de una reproducción con los timbres y efectos de H1. |
| RF-17 | El usuario podrá exportar a MIDI conservando tempo, compás, tiempos, velocidades y separación por capas. Se indicarán los elementos de la canción que no puedan representarse en el archivo. |
| RF-18 | El usuario podrá generar archivos de audio, inicialmente WAV, a partir de las canciones guardadas. El objetivo de reproducción fiel incluye el arreglo SONG, los instrumentos, la mezcla y los efectos disponibles en la copia. |
| RF-20 | El usuario podrá regenerar el audio en el PC sin conectar el FM‑1, usando el motor original de H1. Se indicarán la versión del motor, ajustes sustituidos y diferencias conocidas de reproducción. |

## 5. Interfaces

| ID | Requisito |
|---|---|
| RF-21 | Además de la CLI habrá una GUI de escritorio y otra móvil para Android e iOS. Podrán ofrecer flujos y funciones distintos, compartiendo el núcleo y los formatos. Para las funciones comunes una misma captura dará resultados equivalentes. |

## Criterio de aceptación de la primera entrega de flash

Con un FM‑1 compatible y sin cambios entre lecturas, dos descargas deberán
producir imágenes binarias idénticas. Tras desconectar el instrumento, el
usuario deberá poder verificar la copia local. Una transferencia interrumpida
no deberá figurar como válida ni reemplazar una copia previa. La aceptación
de esta entrega no requiere escribir en el dispositivo. Para validar cada
perfil de lectura, comprobar además el contenido frente a una referencia
física independiente del mismo estado: dos lecturas iguales podrían repetir
el mismo error.
