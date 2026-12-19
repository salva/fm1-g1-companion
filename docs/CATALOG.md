# Biblioteca privada de tomas (Linux)

Selecciona una carpeta existente. **Importar** acepta BIN, ZIP o proyecto
JSON; para un BIN se muestra el JSON contiguo y se puede elegir otro. La
previsualización valida sin publicar. Una huella de entrada incluye el JSON:
si cambia entre la revisión y el guardado hay que revalidar. Los errores
quedan por fila. **Cancelar lote** detiene las pendientes y solicita cancelar
la actual hasta el punto de publicación. Las confirmadas permanecen.

**Reindexar** vuelve a leer los registros y comprobar los archivos. No hay
índice persistente que reparar. La ficha distingue integridad local, referencia
externa e interpretación; una imagen archivada puede carecer de canción
interpretable. La fecha desconocida no se sustituye por `mtime`. Se puede
retirar una referencia sin borrar la toma y deshacer esa operación. **Localizar
paquete** repone un paquete ausente sólo si coincide su SHA-256 completo.

**Migrar ZIP antiguos** incorpora las entradas `colección/<sha256>.zip` sin
alterarlas. Se puede repetir después de una interrupción. Si se mueve la
raíz completa hay que confirmar su identidad al volver a migrar. Un ZIP legado
no permite recuperar las ocasiones perdidas al deduplicarlo. Las órdenes
`library add` y `library list` siguen gestionando exclusivamente el formato
anterior. Las sesiones de edición se gestionan por separado.

## CLI

```sh
fm1-h1 library preview toma.bin --metadata lectura.json
fm1-h1 library take Biblioteca Ensayo toma.bin --metadata lectura.json
fm1-h1 library migrate Biblioteca
fm1-h1 library catalog Biblioteca
fm1-h1 library check Biblioteca ID
fm1-h1 library label Biblioteca ID --version 0 --name Bruma --add Directos
fm1-h1 library copy Biblioteca ID /media/otro/copia.zip
fm1-h1 library compare primera.zip segunda.bin --second /media/otro/copia.zip
```

`take --expected HUELLA --request CLAVE` vincula la operación a la
previsualización (`expected`) y permite repetir una solicitud sin crear otra
ocasión. Usar una clave nueva para cada ocasión. `catalog` y `migrate` devuelven
listas JSON: revisar el campo `error` de **cada** fila. `compare` coteja
imágenes, no contenedores; comprobar `identicas` y `segundo_soporte`. El
segundo archivo se compara contra A. El software no prueba la independencia de
las dos lecturas ni la separación física de los soportes.

## Almacenamiento y recuperación

Conservar **toda** la carpeta `.fm1` en privado. `takes/ID` contiene el
original independiente, su JSON asociado si existe, el ZIP de la ocasión
para imágenes, el registro con su suma y las referencias versionadas.
`objects/` conserva además las imágenes por SHA-256. Esta redundancia consume
espacio. `root.json` identifica la raíz legada y `reservations/` vincula la
huella de la tupla raíz/ruta relativa/huella de archivo con un ID reservado
antes de publicar. No eliminar estos archivos como si fueran una caché.

Lectores y escritores usan bloqueo compartido/exclusivo sobre la raíz.
Se sincronizan los archivos en una carpeta temporal privada y se publica
la toma por cambio de nombre. Un fallo previo puede dejar objetos o temporales
sin toma; no se enumeran ni se limpian automáticamente. Si se pierde la
respuesta tras publicar, reintentar con la misma clave o reindexar. La cola
gráfica y sus claves de petición sólo viven mientras está abierto el diálogo.
