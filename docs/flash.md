# Transferencia de flash por USB-MIDI

El [protocolo G1 v1](../firmware/g1/README.md) ya permite leer la flash completa.
El mapa incluye la ventana de datos `[0x97000,0xE0000)` y el estado fuera de
ella. La tabla de escritura siguiente corresponde exclusivamente a P6.

**El firmware decide dónde se puede escribir. El Companion interpreta los
bytes.** El servicio de transferencia de H1 no analiza canciones, versiones de
registros ni instrumentos. Empaquetar en 7 bits para SysEx y verificar el CRC
son operaciones de transporte: al desempaquetar se recuperan los mismos bytes,
incluidos relleno, sectores borrados y registros desconocidos.

## Permisos en el dispositivo

La lectura permite obtener una imagen completa. Para borrar o programar, el
firmware usa su propia tabla de regiones, nunca la de la imagen o el cliente.
Mapa de referencia del checkout H1 `144e131` (`app/app.h` y `app/app.c`):

| Región | Inicio incluido | Fin excluido | Borrado y escritura |
|---|---:|---:|---|
| Registro circular | `0xC8000` | `0xDC000` | Sí |
| Calibración del panel | `0xDC000` | `0xDE000` | No |
| Bucle antiguo | `0xDE000` | `0xE0000` | Sí |
| Estado H1 | `0xFC000` | `0xFE000` | Sí |
| Cualquier otra región | | | No |

El cliente solicita cambios por identificador de región y desplazamiento
relativo. El firmware rechaza regiones desconocidas, longitudes nulas y
operaciones que no quepan enteras en una región permitida. Comprueba primero
`offset < tamaño` y después `longitud <= tamaño - offset`. Para borrar valida
el sector físico completo y su alineación antes de modificar la flash. Por
ejemplo, escribir dos bytes desde `0xDBFFF` se rechaza sin escribir el primero.
No existe una orden de restauración total que omita estas comprobaciones.

Esta tabla expresa el límite máximo previsto, no permisos ya disponibles.
Las API de plataforma actuales restringen el acceso a los objetos A/B.
Antes de habilitar P6 hace falta un mapa versionado que reserve un marcador
de recuperación de uso exclusivo del firmware, fuera de las regiones que
el Companion puede reemplazar. Sin esa reserva y las pruebas de recuperación
del [plan](PLAN.md#p6), el servicio se limita a lectura.

## Coherencia y restauración

El firmware coordina la sesión con el autoguardado para que la imagen no mezcle
dos estados. Debe impedir que, al terminar una restauración, el estado anterior
en RAM sobrescriba lo restaurado. El Companion conserva el original, comprueba
la compatibilidad del mapa, prepara los sectores completos y verifica por
relectura. Un CRC de transporte correcto no garantiza que el contenido sea
válido para H1 ni que una restauración interrumpida sea atómica.

## Simulación local

`fm1-h1 simulate actual.zip anterior.zip` compara dos capturas G1 0.1.0
verificadas del mismo identificador de firmware y mapa. G1 v1 no expone
un número de serie para distinguir dos unidades idénticas. La primera sirve de copia
previa. Devuelve en JSON sectores de 4096 bytes, número de bytes distintos,
huellas y resumen musical antes y después. Rechaza cualquier diferencia
fuera de las tres regiones de usuario, incluida calibración. El resultado
solo existe en RAM: se puede interrumpir sin modificar archivos ni dispositivo.
Incluye ajustes y registro completo; todavía no permite cargar una canción
aislada conservando los demás ajustes.
