# Decisiones de implementación

Selección para el [plan](PLAN.md), sujeta a las pruebas indicadas. Describe
el destino, no dependencias ya instaladas. Para cambiar una decisión,
registrar aquí la evidencia, la alternativa y el coste de migración.

## D1. Un núcleo Rust y tres interfaces

| Producto | Entregas previstas | Experiencia |
|---|---|---|
| CLI | Linux primero; reutilizable en otros escritorios | Automatización, verificación sin dispositivo y diagnósticos. |
| Escritorio | Linux, después Windows y macOS | Biblioteca, selección múltiple, comparación de versiones, escucha, exportación y restauración. |
| Móvil | Android e iOS | Copia guiada, consulta, escucha y compartir archivos. Sin restauración ni escritura. UC44–45 se investigan sólo en escritorio de prueba. |

Son **tres interfaces, dos familias de GUI y un núcleo**. No son cinco
implementaciones del protocolo. Las GUI tendrán puntos de entrada, navegación
y ciclos de publicación independientes. Compartir presentación cuando aporte
valor (progreso, mensajes o tema), sin obligar al teléfono a reproducir una
pantalla de escritorio reducida. Una función pendiente en móvil no bloquea la
CLI. El formato de archivo y la interpretación deben coincidir entre versiones
compatibles; ante esquemas nuevos, preservar el original y limitar operaciones.

## D2. Rust para la lógica y la CLI definitiva

Usar un workspace Cargo. Empezar por una biblioteca y una CLI delgada (`clap`).
Rust permite expresar estados de sesión y errores con tipos, comprobar límites
al leer binarios, trabajar sin runtime de UI e integrar el motor C. La CLI
llama directamente a la biblioteca. El coste real es compilar para varios
destinos y mantener una interfaz nativa. Preferimos asumirlo una vez para
poder cambiar cualquiera de las dos GUI. El tamaño de la flash por sí solo
no justifica Rust.

La CLI Python/Mido sigue disponible como camino probado y referencia durante
la transición. Mantener sus comandos y archivos; no construir otro protocolo
de flash en Python ni exigir Python a las apps. No sustituir el ejecutable
actual hasta comparar resultados y documentar diferencias.

## D3. Flutter y Dart para ambas GUI, no para el dominio

Primera elección por la cobertura de [escritorio y móvil](https://docs.flutter.dev/reference/supported-platforms)
y la posibilidad de tener dos aplicaciones con paquetes compartidos. Probar
un enlace C estrecho mediante [Dart FFI](https://dart.dev/interop/c-interop):
objetos opacos, operaciones asíncronas con progreso y errores versionados.
El protocolo, los perfiles de H1 y los permisos efectivos no se codifican
en widgets. Probar accesibilidad, teclado y ratón en escritorio y suspensión
y almacenamiento privado en móvil. Si un sistema necesita una UI nativa,
puede usar la misma frontera C sin modificar archivos ni casos de uso.

## D4. MIDI y audio nativos donde importa

* Linux: probar `midir` sobre ALSA con SysEx habilitado. Evaluar sus backends
  en Windows y macOS con los mismos vectores y dispositivo real.
* Android: adaptador Kotlin para [Android MIDI](https://developer.android.com/reference/android/media/midi/MidiReceiver).
  iOS: adaptador Swift para [CoreMIDI](https://developer.apple.com/documentation/coremidi/midieventpacket).
  La integración móvil se valida con hardware, no por el mero hecho de que
  Flutter compile. Ningún plugin es dueño de la sesión de flash.
* Motor: enlazar el **C99 de `core/` de H1** (MIT) fijando versión, licencia
  y créditos de muestras. El firmware sigue en C sobre fm1-base y BSP; no
  enlazar la plataforma de firmware en las aplicaciones. Revisar obligaciones
  MPL de esos componentes al distribuir cambios del firmware. Empaquetar el
  motor con cada app, estáticamente donde corresponda. Nunca ejecutar código
  extraído de una imagen. TiMidity++ solo da preescucha genérica al prototipo.
* Separar generación de PCM de su reproducción. Elegir backend de salida
  tras probar formato, latencia, interrupciones y dispositivos de cada SO.
  La exportación WAV no depende de una salida de audio instalada.

## D4a. Puente de escritorio transitorio

La entrega Linux ya abre proyectos y genera MIDI y WAV mediante el binario
Rust empaquetado. Mantenerlo durante el rediseño: el proceso nuevo aísla
el estado estático del motor, a cambio de arranque, E/S temporal y
cancelación más compleja. No replicar lógica musical en Flutter. Antes de
adoptar ABI en escritorio, comparar latencia, recuperación y 100 ciclos con
el puente [documentado](ARCHITECTURE.md). En móvil la prueba de ABI y
reinicio del motor sigue siendo obligatoria; no empaquetar la CLI allí.

## D5. Alternativas consideradas

| Alternativa | Ventaja | Por qué no es la base elegida |
|---|---|---|
| Python + Qt | Menor cambio hoy | Empaquetar intérprete y extensiones nativas en móvil añade trabajo y dependencia de Python. |
| Dart puro + Flutter | Menos lenguajes y enlaces | Muy viable si las dos GUI siguen en Flutter. Dificulta alojar la misma lógica en clientes nativos sin incorporar Dart y sigue necesitando enlace C para H1. |
| C++ + Qt/QML | Un ecosistema para audio e interfaces | Mayor carga de gestión manual en los lectores de imágenes y condiciones de distribución de Qt que habría que evaluar por destino. |
| Rust con GUI nativa por SO | Integración máxima | Multiplica la implementación de vistas y pruebas; reservarlo para plataformas donde Flutter no cumpla. |

## Cuándo reconsiderar

P1 prueba binario Linux, motor C, paquete compartido y enlace de GUI.
Rust y Dart implican mantener además C, Kotlin y Swift. Registrar por destino
duración de compilación limpia, tamaño instalado, pasos manuales y líneas
de enlace no generadas. Exigir instalación sin SDK de desarrollo, una sola
implementación de la lógica y cero errores en 100 ciclos de apertura,
importación, render y cancelación, sin recursos retenidos al cerrar. Si falla
algún criterio o el enlace manual supera al código de dominio compartido,
comparar el mismo caso con Dart puro antes de ampliar la API. Si solo falla MIDI, cambiar el adaptador;
si falla la UX, cambiar la GUI afectada. No esperar al soporte móvil para
entregar conservación en Linux. Repetir las pruebas de contrato al actualizar
Rust, Flutter, el motor o la versión del protocolo.
