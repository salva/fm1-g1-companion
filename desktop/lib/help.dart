import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

// Allowlist fields rather than trying to redact arbitrary subprocess output.
String diagnostic(String version, Session? session, String? category) {
  final engine = session?.info['delivery']?['engine'];
  return [
    RegExp(r'^g1-core \d+\.\d+\.\d+$').hasMatch(version)
        ? version
        : 'G1 Companion',
    'Plataforma: Linux · Flutter',
    if (engine is String && RegExp(r'^[a-f0-9]{40}$').hasMatch(engine))
      'Motor G1: $engine',
    'Perfil: ${session == null ? "sin proyecto" : "G1W1"}',
    switch (category) {
      'update' => 'Actualización sin confirmar. Revisa el registro en ~/.local/share/g1-companion/updates/.',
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
