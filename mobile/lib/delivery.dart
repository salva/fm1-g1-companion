import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'abi.dart';

const _channel = MethodChannel('fm1/delivery');
const _private = 'Sólo en privado. Tu copia sigue aquí.';

Future<String> deliverFile(
  File file, {
  required bool share,
  required bool privateBackup,
}) async {
  final ext = file.uri.pathSegments.last.split('.').last.toLowerCase();
  if (privateBackup
      ? share || !const {'zip', 'bin'}.contains(ext)
      : !const {'mid', 'wav', 'json'}.contains(ext)) {
    return _private;
  }
  try {
    return await _channel.invokeMethod<String>('deliver', {
          'path': file.path,
          'share': share,
          'privateBackup': privateBackup,
        }) ??
        _uncertain;
  } on MissingPluginException {
    return _private;
  } on PlatformException {
    return _uncertain;
  }
}

const _uncertain =
    'Destino incierto · compruébalo antes de repetir. Tu copia sigue aquí.';

Future<int?> _space() async {
  try {
    return await _channel.invokeMethod<int>('space');
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

Future<String?> chooseDelivery(
  BuildContext context,
  Song song,
  String revision,
) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _Delivery(song, revision),
);

class _Delivery extends StatefulWidget {
  const _Delivery(this.song, this.revision);
  final Song song;
  final String revision;

  @override
  State<_Delivery> createState() => _DeliveryState();
}

class _DeliveryState extends State<_Delivery> {
  final space = _space();
  late final song = widget.song;
  late final data = song.info['song'] as Map;
  late final plan = data['delivery'] as Map? ?? const {};
  late final pcm = plan['pcm_bytes'] as int?;
  late final wav =
      plan['wav_supported'] == true &&
      pcm != null &&
      pcm! > 0 &&
      pcm! + 128 < 0xffffffff;
  late final choices = {
    'mid': ('MIDI', song.midi.isNotEmpty),
    'wav': ('WAV', wav),
    'json': ('Proyecto editable', song.canShareProject),
  };
  late String? selected = choices.keys.where((k) => choices[k]!.$2).firstOrNull;

  void close(String? value) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, value);
    }
  }

  String get summary {
    final layers = data['music']?['layers'] as List?;
    final effective = (data['capas'] as List?)
        ?.where((l) => l['efectiva'] != false)
        .map((l) => l['capa'])
        .toSet();
    final solo = layers
        ?.where(
          (l) =>
              l['solo'] == true &&
              data['music']['layers_enabled'] != false &&
              (effective?.contains(l['id']) ?? true),
        )
        .map((l) => l['id']);
    final duration = (data['duracion_segundos'] as num?)
        ?.toStringAsFixed(2)
        .replaceAll('.', ',');
    return [
      data['modo'],
      switch (data['SONG']?['activo']) {
        true => 'SONG activo',
        false => 'Una vuelta · SONG inactivo',
        _ => null,
      },
      if (solo != null) 'Solo: ${solo.isEmpty ? "no" : solo.join(", ")}',
      if (duration != null) '$duration s',
    ].whereType<String>().join(' · ');
  }

  String get description {
    final midi = plan['midi'] as Map? ?? const {};
    return switch (selected) {
      'mid' =>
        'cancion.mid · Arreglo completo\n'
            'Tipo 1 · 96 PPQ · ${song.info['tracks'] ?? '—'} pistas · '
            '${song.info['attacks'] ?? midi['attacks'] ?? '—'} ataques\n'
            'Sin timbres ni FX H1. El arpegiador puede sonar distinto. '
            'Redondeos: ${midi['rounded_events'] ?? '—'} · posibles colisiones. '
            'Se reutilizan canales tras 15 pistas musicales.',
      'wav' =>
        'cancion.wav · Arreglo completo\n'
            'Motor H1 ${plan['engine'] ?? '—'} · Estéreo 44,1 kHz/24 bits\n'
            'MASTER al máximo con el límite H1, sin emular altavoz ni añadir cola. '
            'No necesita salida de audio.\n'
            'PCM: $pcm bytes más cabecera · límite WAV: menos de 4 GiB.',
      'json' =>
        'proyecto.json · Para continuar en escritorio\n'
            'Ambos patrones, ajustes H1 y arreglo de esta revisión. '
            'Sin firmware, calibración ni imagen. Máximo 4 MiB.',
      _ => 'No hay formatos disponibles para esta revisión.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = choices[selected]?.$1;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Exportar música',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            Text(widget.revision, style: theme.textTheme.titleMedium),
            Text(summary),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final entry in choices.entries)
                  ChoiceChip(
                    label: Text(entry.value.$1),
                    selected: selected == entry.key,
                    onSelected: entry.value.$2
                        ? (_) => setState(() => selected = entry.key)
                        : null,
                  ),
              ],
            ),
            Card.filled(
              margin: const EdgeInsets.symmetric(vertical: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(description, style: theme.textTheme.bodyLarge),
                ),
              ),
            ),
            if (selected == 'wav')
              FutureBuilder<int?>(
                future: space,
                builder: (_, snapshot) => Text(
                  'Espacio privado libre: ${snapshot.data == null ? "sin determinar" : "${snapshot.data} bytes"}. '
                  'Reserva espacio también para la copia de destino.',
                ),
              ),
            if (!song.canShareProject)
              const Text(
                'JSON bloqueado: no se pudo garantizar que todos los campos sean musicales y revisados dentro del límite de 4 MiB. Conservamos el original íntegro.',
              ),
            if (!wav)
              const Text(
                'WAV no disponible: falta el plan de audio o se supera el límite del formato.',
              ),
            if (song.midi.isEmpty)
              const Text('MIDI no disponible. No se recortará el arreglo.'),
            if (label != null) ...[
              const Divider(height: 24),
              const Text(
                'Guarda con un nombre nuevo o comparte un único archivo con acceso temporal de lectura.',
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => close(selected),
                child: Text('Guardar $label…'),
              ),
              OutlinedButton(
                onPressed: () => close('share:$selected'),
                child: Text('Compartir $label…'),
              ),
            ],
            TextButton(
              onPressed: () => close(null),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
  }
}
