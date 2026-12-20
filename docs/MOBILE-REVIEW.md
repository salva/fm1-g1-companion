# Revisiones móviles · registro de decisiones

## R0 · 20 de diciembre de 2026

Revisiones independientes de funcionalidad, interacción y arquitectura.
Base `6756c52`; no se confunde aceptación de diseño con validación en placa.

| Fallo reproducible o riesgo | Resolución exigida | Prueba decisiva |
|---|---|---|
| Una toma A sustituida por otro JSON válido se acepta al volver de B | Huella por ocasión, migración explícita de tomas antiguas | A alterada y B íntegra, reconstrucción sin índice |
| El éxito MIDI era requisito de apertura | Resultados independientes, conservar captura aunque no haya canción | Fallo de conversión/MIDI/render por separado |
| JSON ajeno puede crecer al reserializar o llevar campos privados | Lista cerrada, relectura y límite final | Marcador desconocido, entrada compacta cerca del límite |
| La interfaz original omitía edición, par BIN y copia externa | Contrato táctil M03, M10, M13 y M15–26; acciones explícitas y alternativas a gestos | Bifurcar, reiniciar, reabrir, comparar ambas ramas |
| Una máscara efectiva oculta pertenencias SONG bajo Solo | Separar `music.arrangement` de `SONG.capas_por_parte` | Seleccionar una parte con Solo activo sin cambiar música |
| Aviso de entrega incierta sobrescrito al abrir otra toma | Aviso independiente del cursor; no reenviar | Caída en selector A, abrir B, reiniciar y reconocer |
| `h1_init` no limpia el motor; LLVM añade dependencia y estado difícil de auditar | Proceso Android privado por mezcla; control independiente del render | A→B→A, cancelación tardía y muerte del trabajador |
| Una entrega SAF parcial puede quedar visible fuera de la app | Garantía de publicación local, relectura externa cuando sea posible, incertidumbre en otro caso | Proveedor lento, truncado o no legible |
| 100 % leído sin ACK final; riesgo de impedir guardado posterior | Cierre obligatorio y caducidad; validación física antes de activar | Perder último acuse y repetir en placa con autoguardado |

Segunda lectura independiente de casos `95c14f9`, plan `691157c` y decisiones
técnicas `a524b05`: sin nuevos bloqueantes de contrato. Segunda revisión de
interacción `3b1ee50`: cerrados los cinco hallazgos de diseño. Aún requieren
evidencia de ejecución los casos de [aceptación](MOBILE-USE-CASES.md).
