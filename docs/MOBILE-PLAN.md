# FM‑1 en el teléfono · plan de ejecución

Punto de partida: `6756c52`, [pantallas del prototipo](android-capturas/android.png).
En ese prototipo el APK importaba, validaba y entregaba MIDI/JSON sin reproducir.
La edición móvil amplía el alcance original de UC40; no cambia el proyecto
`fm1-companion/song/1`, la interpretación H1, ni habilita escritura en el FM‑1.

**Resultado Android:** R0–R3 integrados, R4 disponible para enumeración y
ensayo de laboratorio. R5 documenta [pruebas y excepciones](ANDROID.md)
y [revisiones](MOBILE-REVIEW.md). La prueba física sigue abierta.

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

## Cobertura y responsables de integración

| Casos | Entrega y frontera | Regresión obligatoria |
|---|---|---|
| M01–05, M10 | R1, archivo privado y catálogo; R2, salida privada separada | Migrar sin inventar procedencia; preservar el original aunque la conversión falle. Verificar par y comparar imágenes. |
| M06–09 | R4, transporte de plataforma y protocolo; habilitación física aparte | Sin transmisión al enumerar; no aceptar sesión distinta, lectura parcial ni cierre sin confirmar. |
| M11–14 | R1, resumen y capas; R2, transporte; R3, diagnóstico | La navegación no cambia la música. Distinguir posición de escucha, parte seleccionada y máscara almacenada. |
| M15–21 | R3, secuencias, LOOP, STEP y SONG | Un cambio validado por confirmación. Sin mutación por zoom, navegación ni cancelación. |
| M22–26 | R3, mezcla, sonido e historial | Reasignación en ambos patrones; Solo efectivo. Rama anterior disponible tras cierre. Distinguir borradores y cambios confirmados. |
| M27–32 | R2, exportador y selector; R1–4, sesión y diagnóstico | Releer entrega privada antes de delegar. No repetir tras suspensión. No compartir flash ni rutas mediante el flujo musical. |
| M33–35 | Todas las vistas, revisión transversal en R5 | Alternativas a gestos, selección persistente, texto al 200 %, objetivos de 48, foco y lector. |

El coordinador integra navegación, invalidación al suspender, selección y
gestión de tareas. Los módulos de plataforma no abren rutas de Flutter ni
deciden qué revisión está activa. Cada hoja de edición trabaja sobre una
revisión identificada y devuelve una propuesta; el coordinador la rechaza
si la sesión cambió. Las operaciones que cambian de aplicación se registran
antes de invocar el selector y no se confunden con una confirmación de salida.

## Evidencia

Condiciones añadidas en la revisión adversarial de `6756c52`:

1. R1: conservar por ocasión la primera huella con su procedencia; en la
   migración etiquetar la primera lectura local, no retrotraer su fecha.
   Alterar A con otro JSON válido, abrir B y volver a A: detectar el cambio.
   Un índice roto no impide reconstruir tomas. Un fallo de MIDI no impide
   consultar el documento ni preparar audio.
2. R2: volver a validar el JSON que se entrega (límite 4 MiB tras serializar);
   tratar extensiones no reconocidas como contenido no revisado. WAV por
   bloques, sin un `Uint8List` de toda la mezcla. Exigir igualdad PCM exacta
   en la misma arquitectura/configuración; registrar diferencias entre
   arquitecturas sin asumir equivalencia. Usar [banco C](FIDELITY.md).
   Invalidar también inicio de reproducción pendiente al perder foco.
3. R3: la publicación de la revisión precede al avance del puntero; interrumpir
   antes y después, recuperar la última íntegra y las ramas. Un aviso de destino
   incierto sobre A sobrevive a abrir B y reiniciar hasta reconocimiento explícito.
4. R4: cubrir identidad insuficiente, ocupado, duplicación de página, CRC y
   pérdida del último ACK incluso al 100 %. La activación física requiere
   el recorrido de autoguardado de M06–10 en placa separada.
5. R5: añadir 320 dp, teclado visible y 16 partes. Dejar constancia por caso
   y plataforma del resultado real y de las verificaciones pendientes.

Usar datos sintéticos, sólo el emulador seleccionado y un directorio temporal
privado para las pruebas. No guardar datos del usuario en Git ni borrar el AVD.
Anotar resultado, revisión, configuración y diferencia entre prueba de widget,
prueba en emulador y prueba física. Los casos sin prueba mantienen su estado
pendiente. Comparar las imágenes en anchura compacta, con texto ampliado y
en horizontal; comprobar acceso sin gestos precisos ni dependencia del color.
