# Actualización experimental de G1

Usa una plantilla `.g1update` de una compilación `G1_DYNAMIC=1` de
confianza. La suma de la plantilla comprueba integridad, no autoría.
El cargador de migración se comprueba por SHA-256 y debe anunciar
`ota-FM-1_904`. Un cargador distinto requiere revisar la compatibilidad
antes de actualizar la huella en `fm1/updates.py`.

Prueba sin dispositivo:

```sh
./g1-companion plan firmware.g1update captura.zip trabajo
python3 ../g1/tests/migrate_loader.py trabajo
./g1-companion verify trabajo lectura-posterior.zip
```

`plan` necesita una carpeta nueva. Conserva `before.zip` y `migration.g1job`
juntos. Se reconstruyen las páginas vivas de GFP1, incluyendo fragmentos
compartidos, ajustes y proyectos. Se reserva espacio para autoguardado y
recolección. El mapa 4 reutiliza regiones antiguas: los datos ajenos a
GFP1, salvo ajustes de panel reconocidos, sólo quedan en la copia. El
arranque residente, los cinco sectores de recuperación y el sector de
fábrica no forman parte del volumen.

`update firmware.g1update trabajo` captura, prepara, instala y vuelve a
leer la flash. `resume trabajo` sólo continúa con el cargador de migración
activo. Si el instrumento ya reinició en G1, descarga otra copia y usa
`verify`. No envíes el trabajo a un instalador genérico. Si cambia un banco
con código nativo hay que reconstruirlo para el destino y seleccionar
`--replace-sounds` explícitamente. Esta opción sustituye el banco completo.

Validación realizada en simulador y modelo NOR. Falta comprobar en
hardware el arranque con metadatos compactos y la recuperación física.

## Datos de fábrica y recuperación

`plan` también admite un volcado completo de un FM-1 no G1 obtenido con
m-flasher (`.bin` de 1 MiB y `.json` homónimo, o los dos en un ZIP).
Comprueba el modelo y SHA-256, conserva la copia y crea una sesión inicial
con el motor G1. No importa proyectos de otro firmware. Esta ruta es para
preparación y verificación sin dispositivo; `update` y `resume` requieren G1.

Si hay un solo byte distinto de FF en `0xFF000..0xFFFFF`, Companion guarda
los 4096 bytes exactos en `/system/factory.bin` (GFP1, clave 34, PackBits).
También lo hace al actualizar G1. Un conflicto con una copia anterior
detiene la preparación. El cargador nunca escribe el sector original.
`/system/recovery.bin` es una vista de sólo lectura de la zona reservada
de la captura G1; no se copia al espacio de proyectos ni se restaura.

```sh
./g1-companion system captura.zip
./g1-companion system captura.zip --extract /system/factory.bin fabrica.bin
./g1-companion plan firmware.g1update volcado.bin trabajo
```
