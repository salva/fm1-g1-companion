# U6 · Simulación local de datos y de canción

Las dos operaciones devuelven un informe JSON. No aceptan un puerto ni un
destino de salida. Interrumpirlas descarta el trabajo en memoria. Una huella
de resultado identifica los bytes comparados; no contiene una imagen.

## UC42 · Dos capturas

`fm1-h1 simulate actual.zip anterior.zip` incluye los ajustes y todos los
registros de las [regiones de usuario](flash.md). Exige dos capturas
verificadas G1 0.1.0, mapa y protocolo 1, con la misma identidad de firmware.
Esa identidad no distingue dos FM-1 iguales. Una diferencia en un sector
protegido rechaza toda la operación. Imágenes iguales dan cero cambios.

## UC43 · Una revisión sobre su copia previa

`fm1-h1 simulate-song actual.zip revision.json` o Biblioteca → Simular
sólo canción con el proyecto abierto. Elige el ZIP de origen.

En Rust, abrir el ZIP G1 con `Image::open`, leer el [proyecto](PROJECT.md)
con `RenderInput::read` y pasar ambas referencias a `archive::simulate_song`.
El adaptador admite un subconjunto deliberado:

1. Seleccionar estado A/B y registro vigente mediante `Song::parse` en la
   copia previa. Exigir H1H1 v9 y H1LP v2 con H1SG, perfil `H1@144e131`.
   Los offsets y secuencias de `source` del proyecto no deciden el destino.
2. Validar componentes y revisión con `RenderInput::build`. El registro
   original del proyecto debe coincidir byte a byte con el vigente. Así
   pueden evaluarse ediciones de LOOP, STEP, capas y SONG sin importar
   bytes reservados de otra canción. Del estado efectivo sólo pueden variar
   tempo y swing. Por ejemplo, modificar FX del primer banco da
   `No simulable: H1H1+37: …` si cambia el primer control.
3. Simular la sustitución en el mismo emplazamiento y con las mismas
   secuencias. Corregir longitud y CRC del registro y CRC de datos y
   cabecera del estado. Redimensionar sólo si cabe en el segmento vigente
   y todo el espacio posterior al cuerpo original está borrado. Rechazar
   otros segmentos no vacíos: `ring_start` podría limpiarlos al arrancar.
4. Volver a recorrer A/B y el anillo desde los bytes en RAM. Comparar
   ubicación y secuencia de ambos ganadores y todos sus bytes de contenido
   con la revisión efectiva. Repetir la comparación por sectores de UC42.
   Cualquier error termina la simulación sin recurrir a una reposición total.

`cambios` indica los componentes distintos y `detalle_H1SG` separa los
ajustes del secuenciador, pasos, capas y arreglo. `seleccion_antes` y
`seleccion_releida` permiten contrastar los ganadores. `preservados`
enumera lo conservado; `sectores` cuenta también cambios de longitud y CRC.

## Evidencia y límites

```sh
cargo test --offline --locked --test simulation --test flash
cargo test --offline --locked --features midir --test simulation --test flash
```

`tests/simulation.rs` abre un ZIP sintético y compara la huella de todo el
resultado con una referencia construida por separado. Incluye estado B,
giro de secuencia del anillo, registro anterior, ajuste opaco y calibración.
Prueba asimismo revisión idéntica, reducción, falta de espacio, datos
posteriores, limpieza potencial, FX globales, base ajena y corrupción.

La relectura comprueba la selección del lector Rust, no ejecuta el firmware
ni comprueba sonido, RAM pendiente o autoguardado. Con la captura real G1
de referencia la revisión original dio 0 cambios; al pasar de 120 a 125 BPM
se identificaron 9 bytes diferentes en el sector de estado 0xFC000 (tempo
y CRC). **UC44–45 siguen reservados**: no hay identificación
inequívoca de unidad, permisos de escritura ni recuperación persistente
demostrada ante cortes. El informe no concede autorización de escritura.
