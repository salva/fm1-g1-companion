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

## R5 · primera auditoría de implementación

| Riesgo hallado | Corrección y comprobación |
|---|---|
| Una URI preexistente con tamaño desconocido podría truncarse | `a80d25c`: exigir destino de tamaño cero, cancelar con incertidumbre si el proveedor se bloquea, limitar adjuntos. |
| Compartir un JSON no autorizado por la ABI | `feb1852`, `0a35b89`: doble comprobación al elegir y al preparar. El selector alternativo aplica la misma barrera. |
| Reproducir demasiado pronto al cancelar; acumulación de WAV | `9957e83`: serializar la espera cancelable, eliminar solicitudes abandonadas y limitar caché. |
| El historial verificaba sólo BIN en un par BIN + JSON | `2524c37`: cotejar la referencia compuesta al abrir y editar. |
| Retroceso silencioso al recuperar árbol; reanudación durante cierre USB | `00206f5`: propagar aviso y recuperar al terminar el cierre. |
| Texto grande ocultaba la repetición y la búsqueda | Transporte completo desplazable cuando falta altura; barra compacta sobre área segura en edición. |

### Segunda revisión y regresiones de integración

La revisión independiente de la ventana y capturas no identificó P0/P1
pendientes en su alcance. Se renovó la captura del patrón tras corregir
el solapamiento con la barra de Android. La prueba integrada reprodujo
dos problemas que los widgets aislados no detectaban: claves de scroll
compartidas con la ficha de origen y pérdida del formulario al aparecer
un aviso de borrador con el teclado abierto (`ba3ad93`, `88debbd`).
El AVD también reveló dos alias de la ruta privada de Android: resolver
la raíz del sistema antes de validar el subdirectorio corrigió el render
(`0e8fd81`). Véanse [resultados y límites por caso](ANDROID.md).

### Reproducir sin instrumento

Desde la raíz, tras [preparar Android](ANDROID.md), con `TMPDIR` privado:

```sh
source ~/Android/fm1-env.sh
cargo build --locked --release --lib --bin fm1-h1
demo=$(mktemp -d)
python3 tools/mobile_demo.py "$demo/Bruma.json"
export FM1_BRUMA="$demo/Bruma.json"
(cd mobile && flutter test --no-pub)
bash mobile/build-android.sh x86_64
adb -s emulator-5556 install -r mobile/build/app/outputs/flutter-apk/app-x86_64-release.apk
adb -s emulator-5556 push "$FM1_BRUMA" /sdcard/Download/
adb -s emulator-5556 shell am start -n com.example.fm1_mobile/.MainActivity
python3 tools/mobile_avd.py list
```

Usar un nombre libre en Descargas. Biblioteca → Importar → Bruma.json.
El fichero sintético debe mostrar 96 BPM, 4/4, ocho partes, cinco capas,
40 ataques LOOP, 28 notas STEP, 216 ataques MIDI y 40 s en el arreglo.
Editar → Patrón → Pasos no activa STEP; la activación requiere confirmación.
Tras una edición, deshacer y editar de nuevo desde el mismo padre, comprobar
las dos ramas en Historial. Cerrar y abrir de nuevo sin reiniciar la escucha.
