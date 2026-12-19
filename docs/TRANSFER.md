# Capturas Linux · contrato v1

Compilar con `--features midir`. `ports` enumera sin transmitir. Consultar el
par elegido con `info --exact --port="..."`. G1 lee 1 MiB de memoria
persistida, no la RAM: detener la interpretación y esperar al autoguardado.
Una identidad de firmware no equivale a un número de serie.

`dump copia.zip` y `capture copia.zip cancion.json` aceptan `--port`.
Sin opciones de trabajo crean su propio registro y muestran el ID. Para la
GUI, ejecutar el mismo comando dos veces, con los mismos destinos y puerto:

1. `--prepare '<JSON de info>'` no abre MIDI. Devuelve `{v:1,job:...}`
   después de sincronizar el registro privado en
   `~/.local/share/fm1-companion/transfers-v1/job-…/state.json`.
2. `--job job-…` consume la intención una sola vez. Comprueba puerto exacto
   e identidad antes de reservar. stdout es JSONL UTF-8: `v:1`, `job`,
   `seq` desde 1, `kind`, `data`. `stage` incluye `name`, `progress`
   incluye `bytes`, `artifact` incluye `role` (`zip` o `project`) y
   `sha256` del contenedor publicado y verificado. Sólo `done` con salida 0
   indica fin normal; `cancelled` y `error` (`code`, `remedy`) son terminales
   con salida no nula. stderr es diagnóstico humano. SIGINT cancela lectura
   o suprime conversión pendiente; una publicación iniciada no se interrumpe.
   Esperar el cierre del hijo y de ambos canales, incluso al cancelar.
3. Reconciliar con `info --recover job-…` también tras caída, terminal perdido
   o error de arranque. No consulta MIDI. `running` indica bloqueo activo:
   volver a consultar más tarde. En otro caso invalida inicios pendientes,
   comprueba cada archivo y devuelve `path` y `status`: `verified`,
   `missing`, `pending` (durabilidad o validación pendiente) o `uncertain`
   (atribución insuficiente). Sólo abrir verificados a petición del usuario.
   La recuperación no repite lecturas ni reemplaza destinos. Si sólo falla
   la conversión, usar `project copia.zip otro.json` sin instrumento.

Los clientes Linux compatibles toman flock no bloqueante sobre
`/tmp/fm1-alsa-v1-all.lock`, compartido para un par ALSA conocido, exclusivo
si no se resuelve. Para par conocido toman además bloqueo exclusivo sobre
`/tmp/fm1-alsa-v1-CLIENTE-PUERTO.lock` en decimal normalizado. Los inodos de
bloqueo deben permanecer; no borrarlos para desbloquear. Se requiere el mismo
espacio de nombres de `/tmp`. No impide acceso de otras aplicaciones MIDI.

H1 heredado: `fm1 backup --port PUERTO bucle.syx` guarda sólo el bucle
validado, sin STEP, arreglo ni mezcla completa. Antes de cambiar el único
equipo, seguir la guía de primera copia UC46; el bucle no sustituye la imagen.
