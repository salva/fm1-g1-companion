part of 'transport.dart';

class _Project {
  const _Project(this.path, this.date, this.info, this.error);
  final String path, date;
  final Json? info;
  final String? error;

  static Future<_Project> inspect(
    String path,
    Future<String> Function(List<String>) command,
  ) async {
    var date = 'Fecha desconocida';
    try {
      final stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.file) {
        date = 'Modificado: ${stat.modified.toIso8601String()} (local)';
      }
      final Json info = jsonDecode(await command(['editor-info', path]));
      return _Project(path, date, info, null);
    } catch (e) {
      return _Project(path, date, null, '$e');
    }
  }

  String get description {
    final data = info;
    return [
      path,
      date,
      if (data == null)
        'Sin interpretación musical: $error'
      else ...[
        '${data['modo']} · ${data['bpm']} BPM · ${data['compas']} · ${_time(_length(data))}',
        '${data['music']['layers'].length} capas · LOOP ${data['notas_bucle']} notas · STEP ${data['notas_STEP']} notas',
      ],
    ].join('\n');
  }
}

// Compare the interpreted project, including inactive patterns and settings.
// Events are ordered (including simultaneous events); layers use their IDs.
Iterable<String> _changes(Json a, Json b) sync* {
  const names = {
    'layers': 'Capa',
    'events': 'Evento LOOP',
    'steps': 'Nota STEP',
    'instruments': 'Banco',
    'mode': 'Patrón',
    'tempo': 'BPM',
    'arrangement': 'SONG',
    'meter': 'Compás',
    'bars': 'Compases',
    'layers_enabled': 'Capas activas',
    'step_grid': 'Rejilla',
    'tune': 'Afinación',
    'loop_ticks': 'Ticks LOOP',
    'swing': 'Swing',
  };
  for (final key in {...a.keys, ...b.keys}) {
    final left = a[key], right = b[key];
    if (jsonEncode(left) == jsonEncode(right)) continue;
    final label = names[key] ?? key;
    if (left is List && right is List && key != 'meter') {
      Map<int, dynamic> byId(List list) => {
        for (final (i, item) in list.indexed)
          (key == 'layers' ? item['id'] as int : i + 1): item,
      };
      final x = byId(left), y = byId(right);
      for (final id in {...x.keys, ...y.keys}) {
        final old = x[id], next = y[id];
        if (old is Map && next is Map) {
          final fields = [
            for (final field in {...old.keys, ...next.keys})
              if (jsonEncode(old[field]) != jsonEncode(next[field]))
                '$field: ${old[field]} → ${next[field]}',
          ];
          if (fields.isNotEmpty) yield '$label $id · ${fields.join(' · ')}';
        } else if (old != next) {
          yield '$label $id · ${old ?? '—'} → ${next ?? '—'}';
        }
      }
    } else {
      yield '$label · $left → $right';
    }
  }
}

/// Returns a project path only for an explicit Open. The caller owns the
/// studio session; neither audition nor dismissal creates revisions.
Future<String?> compareProjects(
  BuildContext context,
  String a,
  String b, {
  Future<String> Function(List<String>) command = run,
  Future<Process> Function() open = startPlayer,
}) async {
  final projects = await Future.wait([
    _Project.inspect(a, command),
    _Project.inspect(b, command),
  ]);
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) => _Comparison(projects, command, open),
  );
}

class _Comparison extends StatefulWidget {
  const _Comparison(this.projects, this.command, this.open);
  final List<_Project> projects;
  final Future<String> Function(List<String>) command;
  final Future<Process> Function() open;

  @override
  State<_Comparison> createState() => _ComparisonState();
}

class _ComparisonState extends State<_Comparison> {
  late final t = Transport(command: widget.command, open: widget.open);
  late final List<String> differences;
  int selected = 0;
  bool restarted = false;

  @override
  void initState() {
    super.initState();
    final [a, b] = widget.projects;
    if (a.info != null && b.info != null) {
      differences = _changes(a.info!['music'], b.info!['music']).toList();
      if (differences.isEmpty) {
        differences.add('Sin diferencias en los ajustes y notas comparados.');
      }
      t.bind(a.path, a.info!);
    } else {
      differences = ['Comparación parcial · sólo metadatos disponibles.'];
    }
  }

  void select(int i) {
    if (i == selected) return;
    final project = widget.projects[i];
    final resume = t.active;
    t.pause();
    restarted = t.position >= _length(project.info!);
    t.bind(project.path, project.info!, reset: restarted);
    setState(() => selected = i);
    if (resume) unawaited(t.play());
  }

  @override
  void dispose() {
    t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<String>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) t.pause();
    },
    child: AlertDialog(
      title: const Text('Comparar proyectos · A → B'),
      content: SizedBox(
        width: 740,
        height: 520,
        child: ListView.builder(
          itemCount: differences.length + 1,
          itemBuilder: (_, i) {
            if (i > 0) return SelectableText(differences[i - 1]);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, project) in widget.projects.indexed)
                  SelectableText(
                    '${i == 0 ? 'A' : 'B'} · ${project.description}\n',
                  ),
                if (t.frames > 0) ...[
                  Wrap(
                    children: [
                      for (final (i, name) in ['A', 'B'].indexed)
                        ChoiceChip(
                          label: Text('Escucha $name'),
                          selected: selected == i,
                          onSelected: (_) => select(i),
                        ),
                    ],
                  ),
                  if (restarted)
                    const Text(
                      'La posición alcanza o supera el final. Vuelta al inicio.',
                    ),
                  Material(
                    color: const Color(0xff202825),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: TransportBar(t),
                    ),
                  ),
                ],
                const Divider(),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
        for (final (i, project) in widget.projects.indexed)
          if (project.info != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, project.path),
              child: Text('Abrir ${i == 0 ? 'A' : 'B'}'),
            ),
      ],
    ),
  );
}
