import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

const preservationGuide = '''Primera copia de un H1 sin lectura G1

1. Decide qué toma guardada deseas conservar. Si hay una grabación abierta o dudas sobre datos en RAM, detente. No fuerces un guardado, reinicio ni instalación.

2. Usa M-Flasher fuera del Companion sólo si el procedimiento ya está validado en un equipo de prueba. Haz dos lecturas físicas independientes de 1 MiB, en reposo y sin arranque intermedio. Conserva los BIN y sus JSON.

3. Importa ambas tomas en Biblioteca y coteja sus imágenes, no los ZIP. Si difieren, conserva las dos y no continúes con el cambio de firmware.

4. Copia a un segundo soporte. Vuelve a abrir esa copia, verifica su integridad y coteja de nuevo la imagen antes de considerar completa la preservación.

Un .syx de H1 sólo guarda un bucle. No sustituye a la imagen. La identidad MIDI identifica el firmware, no una unidad física.''';

// Allowlist fields rather than trying to redact arbitrary subprocess output.
String diagnostic(String version, Session? session, String? category) {
  final engine = session?.info['delivery']?['engine'];
  return [
    RegExp(r'^fm1-h1 \d+\.\d+\.\d+$').hasMatch(version)
        ? version
        : 'FM-1 Companion',
    'Plataforma: Linux · Flutter',
    if (engine is String && RegExp(r'^[a-f0-9]{40}$').hasMatch(engine))
      'Motor H1: $engine',
    'Perfil: ${session == null ? "sin proyecto" : "song/1"}',
    switch (category) {
      'transfer' => 'USB-MIDI: revisa la conexión y permisos, espera al autoguardado y comprueba el ZIP antes de repetir.',
      'format' => 'Formato: verifica la copia de origen y comprueba la versión del proyecto.',
      'file' => 'Archivo: comprueba ubicación, permisos y espacio disponible.',
      'revision' =>
        'Sesión: reabre la última revisión íntegra desde Recuperar sesión.',
      'other' =>
        'Operación fallida: revisa el mensaje local antes de reintentar.',
      _ => 'Sin incidencias registradas en esta ventana.',
    },
  ].join('\n');
}

Future<void> showDiagnostic(
  BuildContext context,
  Session? s,
  String? category,
) async {
  String version = '';
  try {
    version = (await run(['--version'])).trim();
  } catch (_) {
    version = '';
  }
  if (!context.mounted) return;
  final text = diagnostic(version, s, category);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Diagnóstico local'),
      content: SingleChildScrollView(child: SelectableText(text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
        FilledButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (ctx.mounted) Navigator.pop(ctx);
          },
          child: const Text('Copiar informe'),
        ),
      ],
    ),
  );
}
