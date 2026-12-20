# FM‑1 en el teléfono · plan de ejecución

Punto de partida: `6756c52`, [pantallas del prototipo](android-capturas/android.png).
El APK importa, valida y entrega MIDI/JSON. «Escucha» todavía no reproduce.
La edición móvil amplía el alcance original de UC40; no cambia el proyecto
`fm1-companion/song/1`, la interpretación H1, ni habilita escritura en el FM‑1.

## Decisiones y dependencias

La prioridad es poder salir con una copia, volver a encontrarla y hacer música
sin depender del PC. Android API 35 x86_64 es el banco ejecutable. Compilar
también ARM64. Mantener el dominio y widgets independientes del host; ocultar
o explicar capacidades ausentes por plataforma. Confirmar iOS, MIDI físico,
latencia audible y accesibilidad asistida en sus propios equipos.

| Entrega | Trabajo | Prueba de salida |
|---|---|---|
| R0 · diseño | [Casos](MOBILE-USE-CASES.md), [interfaz](MOBILE-UI.md), [arquitectura](MOBILE-ARCHITECTURE.md), matriz de riesgos. | Revisión independiente con escenarios de fallo. Resolver contradicciones y volver a revisar antes de implementar. |
| R1 · base y primera imagen | Shell táctil, navegación y biblioteca sobre tomas anteriores. Modelo enriquecido por el núcleo, inspección musical y estado de sesión. | Actualizar el APK anterior **sin borrar datos**; abrir una toma existente, importar el tema sintético multicapas y mostrar capturas de biblioteca y canción. |
| R2 · sonido y entrega | Preparación H1 aislada y cancelable, control de transporte, WAV, MIDI y proyecto por el sistema. | A→B→A y cancelación sin residuos, comparar PCM y MIDI contra escritorio, interrupción y ausencia de salida. Capturar transporte y entrega. |
| R3 · estudio | Revisiones privadas y recuperación, edición por valores, partes, notas, pasos, mezcla y sonido. | Editar y deshacer, bifurcar, cerrar proceso, verificar el original y reabrir. Capturar las herramientas con datos reales de la demo. |
| R4 · dispositivo | USB‑MIDI Android en primer plano, identificación y descarga G1 con preservación previa a conversión. | Simular pérdida de permisos, cancelación y desconexión; comprobar ausencia de dispositivo en AVD. Validación con placa separada. |
| R5 · cierre | Auditoría independiente del código, flujos y capturas. Resolver hallazgos, repetir controles afectados y registrar evidencia. | Formato, análisis, pruebas Rust/Flutter, paquetes Android, regresión offline, fallos y límites publicados. |

R2, R3 y R4 pueden desarrollarse en paralelo con R1 una vez acordadas las
interfaces. Integrar por incrementos. Un fallo de render deja accesibles las
copias y los demás formatos. Un fallo de interpretación conserva la captura.
Si el proveedor no permite releer la entrega, informar de entrega al sistema
sin afirmar integridad remota. Nunca reintentar operaciones externas al volver.

## Evidencia

Usar datos sintéticos, sólo el emulador seleccionado y un directorio temporal
privado para las pruebas. No guardar datos del usuario en Git ni borrar el AVD.
Anotar resultado, revisión, configuración y diferencia entre prueba de widget,
prueba en emulador y prueba física. Los casos sin prueba mantienen su estado
pendiente. Comparar las imágenes en anchura compacta, con texto ampliado y
en horizontal; comprobar acceso sin gestos precisos ni dependencia del color.
