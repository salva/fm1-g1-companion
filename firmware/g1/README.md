# G1 0.1.0 para FM‑1

Diseño para una versión futura: [G1FS, biblioteca y autoguardado con reparto del desgaste](../../docs/G1FS.md).

Variante local de H1 0.4.0, identificada como `G1 FM-1` en USB. Conserva el
motor de sonido, el mapa de almacenamiento y la petición de bucle de H1.
El prefijo de paquete `471` se usa localmente. La extensión de copia es de
solo lectura: no hay operaciones de borrado, programación o restauración en
este protocolo. La actualización del firmware sigue siendo la de fm1-base.

* Paquete: `g1-0.1.0.fwsc` (`FM-1_471000100`), 616099 bytes.
* SHA‑256: `b7fded039ffbb304c891e33c89c5b659476e3f708a45897585492b38e8a95701`.
* Base: [H1 de Jake Handy](https://github.com/jakehandy/h1/tree/144e131c909aeb47dbd3bfa72fbbc2de2a3383e9)
  (MIT), más `g1-0.1.0.patch`. El parche es el código fuente de los cambios
  al checkout, que no se incluye en el repositorio del Companion.
* Submódulos sin cambios, MPL‑2.0: [fm1-base](https://github.com/charlesvestal/fm1-base/tree/548a2b0f5df6111dd96c855387891d461baf5953)
  y [felucca-bsp](https://github.com/hugelton/felucca-bsp/tree/078a38ea46bfe5a255b427d126878294a0b05db3).
  Consultar `LICENSE`, `base/LICENSING.md`, `base/bsp/NOTICE` y `docs/SAMPLES.md`
  en el checkout con sus submódulos para licencias y créditos.

## Reproducir

Con el checkout **limpio de la revisión base** en `repos/h1`, ejecutar desde
la raíz del Companion. Si ya contiene G1, omitir `git apply`.

```sh
git -C repos/h1 submodule update --init --recursive
git -C repos/h1 apply --check ../../firmware/g1/g1-0.1.0.patch
git -C repos/h1 apply ../../firmware/g1/g1-0.1.0.patch
sh repos/h1/tests/run_tests.sh
sh repos/h1/build.sh --release 0.1.0
sha256sum repos/h1/app/build/g1-0.1.0.fwsc
```

Entorno de compilación de referencia: Linux x86‑64, Python con Pillow,
FriBiDi, compilador C de host, `JIELI_TOOLCHAIN` apuntando a
`jieli-linux-toolchains-20260730.1`, `AC79_SDK` al SDK de JieLi
`AC79NN_SDK_V1.2.1_2023-12-13` (`d179b4484759423312073f5fbb232501aa491047`).
Las fuentes de las herramientas figuran en `.github/workflows/ci.yml` de H1.
La prueba `tests/g1.py` utiliza páginas sintéticas deterministas del simulador.

## USB‑MIDI

El Companion consulta primero la identidad estándar FM‑1 corta y extendida
de fm1-base. Para `481` (H1) y `471` (G1), los seis dígitos siguientes
codifican `XX.YY.ZZ`. Una respuesta corta no determina una versión.
En G1 la consulta `I` confirma la versión e identifica el protocolo.

```
petición F0 7D 67 31 01 OP TOKEN[4] PÁGINA[2] CRC[5] F7
respuesta F0 7D 67 31 01 op TOKEN[4] PÁGINA[2] ESTADO DATOS CRC[5] F7
```

`OP` ASCII mayúscula; respuesta en minúscula. Enteros entre corchetes en
dígitos de siete bits, menos significativo primero. Token no nulo generado
por el cliente. CRC‑32 compatible con zlib desde `7D` hasta el final de la
cabecera, incluido ESTADO en respuestas, seguido por los datos **sin**
empaquetar. DATOS: cada grupo de hasta siete bytes se precede por una
máscara con sus bits altos (bit 0 para el primero) y se emiten solo los
siete bits bajos de cada byte.

| OP | Datos de respuesta correcta |
|---|---|
| I | ASCII `G1 0.1.0 H1@144e131 1 1048576 256 1 READ`: nombre, versión, base, protocolo, tamaño, página, mapa y capacidad |
| B | Vacíos. Reserva una sesión por dispositivo cuando está en reposo. |
| R | 256 bytes físicos de la página solicitada (0–4095). |
| E | Tamaño y CRC‑32 de toda la flash, dos enteros de 32 bits little endian. Cierra la sesión. |
| A | Vacíos. Cancela la sesión. |

PÁGINA es cero salvo en `R`. Estado: 0 correcto, 1 ocupado, 2 sin sesión,
3 petición fuera de secuencia, 4 fallo de lectura. Solo se puede repetir
la última página, sin volver a acumular su CRC. Se exige cobertura completa
antes de `E`. Una respuesta de cierre perdida invalida la copia.

El FM‑1 debe estar parado y sin cambios pendientes. Durante la lectura el
bucle principal atiende la transferencia en exclusiva; las interrupciones
de audio y USB continúan. La sesión termina al cambiar la conexión USB, tras
5 s sin avanzar, tras 300 s en total o al cambiar al modo de actualización.
La imagen es de la flash persistida, no de la RAM. Conservarla en privado:
incluye datos de fábrica de esa unidad.
