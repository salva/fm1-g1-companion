import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'h1_audio.dart';

Future<String?> chooseDelivery(
  BuildContext context,
  Session s, {
  bool project = false,
}) {
  final info = s.info;
  final Json delivery = info['delivery'];
  final Json midi = delivery['midi'];
  final solo = (s.music['layers'] as List)
      .where((l) => l['solo'] == true)
      .map((l) => l['id'])
      .join(', ');
  final String engine = delivery['engine'];
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        '${project ? "Guardar copia" : "Exportar"} · r${s.index + 1}',
      ),
      content: SingleChildScrollView(
        child: Text(
          [
            '${info["modo"]} · ${info["bpm"]} BPM · ${info["compas"]} · ${info["duracion_segundos"].toStringAsFixed(2)} s',
            if (project)
              'JSON editable con LOOP, STEP, mezcla y ajustes musicales H1. Sin imagen de flash ni historial local.'
            else ...[
              '${s.music["arrangement"]["enabled"] ? "SONG" : "Una vuelta"}${solo.isEmpty ? "" : " · Solo: $solo"}. Se exporta la revisión completa, sin recortar al intervalo de escucha.',
              'MIDI tipo 1 · 96 PPQ · ${midi["tracks"]} pistas musicales · ${midi["attacks"]} ataques. Sin timbres ni FX; el arpegiador puede sonar distinto.',
              'Reataques de tecla aún activa: ${midi["retriggers"]}. Eventos redondeados: ${midi["rounded_events"]}. Pistas que reutilizan canal: ${midi["reused_channels"]}.',
              if (delivery['wav_supported'])
                'WAV · Motor H1 ${engine.substring(0, engine.length.clamp(0, 10))} · Estéreo 44,1 kHz / 24 bits · ${(delivery["pcm_bytes"] / 1048576).toStringAsFixed(2)} MiB de audio. MASTER máximo con límite H1, sin cola extra.'
              else
                'Supera el límite WAV de 4 GiB.',
            ],
          ].join('\n\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        if (!project)
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'mid'),
            child: const Text('MIDI'),
          ),
        FilledButton(
          onPressed: project || delivery['wav_supported']
              ? () => Navigator.pop(ctx, project ? 'json' : 'wav')
              : null,
          child: Text(project ? 'Guardar JSON' : 'WAV'),
        ),
      ],
    ),
  );
}

// Verify the exact formats published by the bundled encoder, not arbitrary
// user-provided WAV/SMF variants.
Future<void> verifyDelivery(File file, Json report, bool wav) async {
  final stream = await file.open();
  try {
    if (wav) {
      await pcmOffset(stream, report['frames']);
      return;
    }
    final size = await stream.length();
    final bytes = await stream.read(14);
    final data = ByteData.sublistView(bytes);
    bool tag(int offset, String text) =>
        String.fromCharCodes(bytes, offset, offset + text.length) == text;
    final valid =
        bytes.length == 14 &&
        size == report['midi_bytes'] &&
        tag(0, 'MThd') &&
        data.getUint16(8) == 1 &&
        data.getUint16(10) == report['midi']['tracks'] + 1 &&
        data.getUint16(12) == 96;
    if (!valid) throw const FormatException('Tamaño o cabecera incompatibles');
  } finally {
    await stream.close();
  }
}
