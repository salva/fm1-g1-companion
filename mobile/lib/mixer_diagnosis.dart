part of 'mixer.dart';

String _attacks(int count) => count == 1 ? '1 ataque' : '$count ataques';

class _Diagnosis {
  _Diagnosis(this.info, this.id, this.section) {
    final reports = info['capas'] as List;
    final effective = {
      for (final r in reports)
        if (r['efectiva'] == true) r['capa'],
    };
    for (final l in music['layers']) {
      if (l['id'] == id) layer = l;
      if (l['solo'] && effective.contains(l['id'])) solos.add(l['id']);
    }
    for (final n in music[step ? 'steps' : 'events']) {
      if (step && n['step'] >= info['pasos_activos']) {
        if (n['layer'] == id) hidden++;
        continue;
      }
      if (!step && !n['on']) continue;
      final int owner = n['layer'];
      if (owner == 0) free++;
      if (owner == id) notes++;
      if (owner == 0 || !enabled || mask.contains(owner)) admitted++;
    }
    loaded = effective.contains(id);
  }

  final _Json info;
  final int id, section;
  _Json? layer;
  final solos = <int>[];
  late final bool loaded;
  int notes = 0, hidden = 0, free = 0, admitted = 0;
  _Json get music => info['music'];
  bool get step => music['mode'] == 'step';
  bool get enabled => music['layers_enabled'];
  _Json get arrangement => music['arrangement'];
  bool get song => arrangement['enabled'];
  String get pass =>
      song ? 'Parte ${_id(section)}' : 'Una vuelta · SONG inactivo';
  int get volume => 100 - (layer!['attenuation'] as int);
  String get soloNames => solos.map(_id).join(', ');

  // The report has one mask when SONG is off, regardless of saved columns.
  late final List mask =
      (info['SONG']['capas_por_parte'] as List).elementAtOrNull(
        song ? section - 1 : 0,
      ) ??
      [];

  String get membership {
    final List? part = (arrangement['parts'] as List).elementAtOrNull(
      section - 1,
    );
    if (part == null) return 'Sin parte guardada';
    final implicit = !arrangement['known_layers'].contains(id);
    final status = implicit
        ? 'Incluida implícitamente'
        : part.contains(id)
        ? 'Incluida'
        : 'No incluida';
    return '$status en ${_id(section)}${song ? '' : ' · guardada, sin efecto'}';
  }

  String get priority {
    if (!enabled) {
      return 'Solo y Silencio guardados · sin efecto por capas desactivadas';
    }
    if (!loaded) {
      return 'Solo y Silencio guardados · sin efecto en esta capa no efectiva';
    }
    if (solos.isNotEmpty) {
      return 'Solo de $soloNames prevalece. Silencio guardado · sin efecto por Solo';
    }
    if (song) return 'Silencio guardado · sin efecto por SONG';
    return 'Sin Solo ni SONG · se aplica Silencio';
  }

  String get verdict {
    if (layer == null) return 'Sin capa seleccionada';
    if (notes == 0) {
      return hidden > 0
          ? 'Sólo hay notas ocultas en STEP'
          : 'Capa sin notas activas';
    }
    if (!enabled) return 'Capas desactivadas · sin filtro por capa';
    if (!mask.contains(id)) {
      if (solos.isNotEmpty) return 'Fuera por Solo de $soloNames';
      if (song) return 'Fuera por SONG';
      if (layer!['mute']) return 'Silencio activo';
      return 'Fuera de la máscara G1';
    }
    if (volume == 0) return 'Volumen a cero';
    return 'Pasan la máscara: ${_attacks(notes)}';
  }
}

/// Also usable from Escucha; the host owns navigation and audio status.
Future<void> showMixerDiagnosis(
  BuildContext context, {
  required Map<String, dynamic> info,
  required int layer,
  required int section,
  String? output,
  VoidCallback? openMixer,
}) {
  final d = _Diagnosis(info, layer, section);
  final l = d.layer;
  String flag(bool active) => active ? 'sí' : 'no';
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(
              '¿Por qué no suena?',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            Text('${info['modo']} · ${d.pass}'),
            if (l != null) ...[
              Text('Capa ${_id(layer)} · ${l['instrument'] ?? l['part']}'),
              Text(d.verdict, style: Theme.of(ctx).textTheme.titleMedium),
              Text(
                'Notas activas: ${d.notes}${d.step ? ' · Ocultas: ${d.hidden} (desde el paso ${info['pasos_activos'] + 1})' : ''}',
              ),
              Text('Capas habilitadas: ${flag(d.enabled)} · ${d.membership}'),
              Text(
                'Solo: ${flag(l['solo'])} · Silencio: ${flag(l['mute'])} · Volumen: ${d.volume}',
              ),
              Text(d.priority),
              if (d.enabled)
                Text(
                  'Máscara G1: ${d.mask.contains(layer) ? 'pasa' : 'excluida'}',
                ),
            ],
            if (!d.enabled)
              const Text(
                'El instrumento actual no se filtra por las máscaras de capa.',
              ),
            const Divider(),
            Text(
              d.admitted == 0
                  ? 'Vuelta vacía · ningún ataque pasa la máscara'
                  : 'Vuelta completa · ${_attacks(d.admitted)} tras la máscara',
            ),
            Text('Sin capa · ${_attacks(d.free)} sin máscara'),
            Text(
              'Salida: ${output ?? 'sin comprobar. Revisa el reproductor y el volumen del dispositivo.'}',
            ),
            const Text('Pasar la máscara no garantiza señal de audio.'),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                openMixer?.call();
              },
              child: const Text('Ir a Mezcla'),
            ),
          ],
        ),
      ),
    ),
  );
}
