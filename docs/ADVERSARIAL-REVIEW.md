# Revisión adversarial del flujo de canción · 2026-12-19

Base: Companion `761e550`, G1 `2218b7c`, H1 `144e131`. Revisión del
diseño por contraejemplos contra el código de la placa y del lector.
Los criterios siguientes son puertas de aceptación, no pruebas ya superadas.

| Riesgo y contraejemplo | Decisión y prueba exigida |
|---|---|
| Crítico: leer solo `PLAT_DATA_LO..HI` omite `OBJ_STATE` (`app/app.h`). El arreglo sobrevive, pero se pierde el tempo. | Mapa 1: ventana completa `97000..E0000` y estado `FC000..FE000` (hex, fin excluido). G1 v1 exige el MiB entero, incluida la zona de fábrica. Mantener la copia privada separada del proyecto. Contrastar estado y canción con la lectura física. |
| Alto: una captura correcta sin perfil reconocido se pierde si la conversión falla. | Publicar y verificar primero la captura; convertir desde el archivo reabierto. Error de conversión explícito, sin proyecto parcial ni sobrescritura. Probar versión desconocida. |
| Alto: llamar «proyecto» al ZIP con MIDI y WAV obliga a volver a decodificar la flash o a perder timbres. | Documento musical abierto y autónomo, eventos con orden y tiempo, pistas, patrón, arreglo, mezcla y extensión H1. MIDI estándar como intercambio. Reabrir sin imagen, comparar MIDI y PCM; editar y demostrar que ambos consumen la revisión. |
| Alto: `H1State` duplica datos del secuenciador. Una toma guardada durante playback puede dejarlo desfasado. | Seguir `core/h1.c:h1_loop_load`: H1SG aporta secuenciador, pasos, capas y SONG; A/B aporta estado global. Probar discrepancia deliberada y rechazo sin sustitución silenciosa. |
| Alto: `part=66` etiquetado TWANG 2 por dividir por ocho. | `core/internal.h:PART` cuenta nueve posiciones desde H1LP v2; es URCHIN 3. Probar también el noveno algoritmo de LAVA y posición reservada. H1LP v1 usa otra codificación. |
| Alto: notas que cruzan el fin de bucle o comparten tick se alteran al inventar duraciones. | Conservar eventos on/off, orden original, velocidad y longitud de bucle. No afirmar reversibilidad de SMF. Comprobar eventos coincidentes y modo STEP sin sustituir por LOOP. |
| Alto: editar JSON y reproducir los bloques originales en silencio. | Reconstruir en RAM y comparar el modelo regenerado con lo solicitado. Rechazar campos, versiones o cambios no soportados. Validar tamaños antes de entrar al motor C. |
| Alto: un registro anterior íntegro suplanta al vigente incompatible. | Selección de arranque primero; después validar perfil. No explorar el historial como canciones. El fallback antiguo `OBJ_LOOP` de `app_init` queda pendiente de perfil y pruebas. |
| Crítico: asumir que una conversión reversible permite escribir sectores. | La edición y la reproducción no generan imágenes para el dispositivo. P6 independiente requiere simulación, recuperación tras cortes y permisos de firmware. |

**Dictamen:** avanzar con conversión y reproducción locales. No declarar
compatibilidad universal, escritura, equivalencia analógica ni transferencia
selectiva en G1 v1. Quedan por validar el arranque antiguo, las interrupciones
en placa, el render STEP, los límites del motor y el reinicio en proceso.
