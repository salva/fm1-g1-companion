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
