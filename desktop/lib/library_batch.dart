part of 'library.dart';

Future<void> _import(BuildContext context, String root) async {
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Tomas y proyectos',
        extensions: ['bin', 'zip', 'json'],
      ),
    ],
  );
  if (files.isEmpty || !context.mounted) return;
  final paths = files.map((f) => f.path).toSet();
  // An explicitly selected adjacent JSON belongs to the BIN, not a second project.
  paths.removeWhere(
    (p) =>
        p.endsWith('.json') &&
        paths.contains('${p.substring(0, p.length - 5)}.bin'),
  );
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Batch(root, paths.toList()),
  );
}

class _Entry {
  _Entry(this.source, this.request);
  final String source, request;
  String? metadata, adjacent, error, result;
  Json? preview;
  List<String> get args => [
    source,
    if (metadata != null) ...['--metadata', metadata!],
  ];
}

class _Batch extends StatefulWidget {
  const _Batch(this.root, this.paths);
  final String root;
  final List<String> paths;
  @override
  State<_Batch> createState() => _BatchState();
}

class _BatchState extends State<_Batch> {
  late final entries = [
    for (final (index, path) in widget.paths.indexed)
      _Entry(path, '${DateTime.now().microsecondsSinceEpoch}-$pid-$index'),
  ];
  String collection = 'FM-1', message = '';
  bool busy = true, stop = false;
  File? cancel;
  Set<String> known = {};

  @override
  void initState() {
    super.initState();
    preview(entries);
  }

  Future<void> preview(List<_Entry> items) async {
    setState(() {
      busy = true;
      stop = false;
      message = 'Validando originales…';
    });
    try {
      final rows = await _catalog(widget.root);
      known = {
        for (final row in rows)
          if (row['sha256'] != null) row['sha256'],
      };
      for (final e in items) {
        if (stop || !mounted) break;
        e.preview = null;
        e.error = null;
        try {
          if (e.source.endsWith('.bin')) {
            final file = File(
              '${e.source.substring(0, e.source.length - 4)}.json',
            );
            e.adjacent = await file.exists() ? file.path : 'ausente';
          }
          e.preview = jsonDecode(await run(['library', 'preview', ...e.args]));
        } catch (error) {
          e.error = '$error';
        }
        if (mounted) setState(() {});
      }
      message = 'Revisa destino, pares y duplicados. Cada ocasión tendrá su propio ID.';
    } catch (error) {
      message = '$error';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> publish() async {
    setState(() {
      busy = true;
      stop = false;
      message = 'Importando…';
    });
    Directory? temp;
    try {
      temp = await Directory.systemTemp.createTemp('fm1-batch-');
      cancel = File('${temp.path}/cancel');
      for (final e in entries) {
        if (stop || !mounted) break;
        if (e.result != null || e.preview == null) continue;
        setState(() {
          e.error = null;
          message = 'Guardando ${e.source}';
        });
        try {
          final row = jsonDecode(
            await run([
              'library',
              'take',
              widget.root,
              collection.trim(),
              ...e.args,
              '--expected',
              e.preview!['expected'],
              '--request',
              e.request,
              '--cancel',
              cancel!.path,
            ]),
          );
          e.result = row['repetida'] == true
              ? 'Guardada · imagen repetida'
              : 'Guardada';
        } catch (error) {
          e.error = '$error';
        }
      }
      final count = entries.where((e) => e.result != null).length;
      message =
          '${count == entries.length ? "Lote completo" : "Lote parcial"} · $count/${entries.length} confirmadas';
    } catch (error) {
      message = '$error';
    } finally {
      cancel = null;
      if (mounted) setState(() => busy = false);
      if (temp != null) await temp.delete(recursive: true);
    }
  }

  Future<void> associate(_Entry e) async {
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Metadatos', extensions: ['json']),
      ],
    );
    if (f == null || !mounted) return;
    e.metadata = f.path;
    await preview([e]);
  }

  @override
  Widget build(BuildContext context) {
    final seen = {...known};
    final names = <String>{};
    final pending = entries.where((e) => e.result == null).toList();
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Importar · biblioteca privada'),
        content: SizedBox(
          width: 700,
          height: 450,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.root),
              TextFormField(
                initialValue: collection,
                enabled: !busy && pending.length == entries.length,
                decoration: const InputDecoration(
                  labelText: 'Colección · letras, números, - o _',
                ),
                onChanged: (s) => setState(() => collection = s),
              ),
              if (busy) const LinearProgressIndicator(),
              Text(message),
              Expanded(
                child: ListView(
                  children: [
                    for (final e in entries)
                      ListTile(
                        title: Text(e.source),
                        subtitle: Text(
                          [
                            if (e.source.endsWith('.bin'))
                              'JSON: ${e.metadata ?? e.adjacent ?? "comprobando…"}',
                            if (e.preview?['referencia'] == false)
                              'Sin referencia externa',
                            if (e.preview != null &&
                                !seen.add(e.preview!['sha256']))
                              'Contenido repetido',
                            if (!names.add(
                              File(e.source).uri.pathSegments.last
                                  .split('.')
                                  .first,
                            ))
                              'Nombre repetido',
                            e.result ?? e.error ?? 'Pendiente',
                          ].join(' · '),
                        ),
                        trailing: e.source.endsWith('.bin') && e.result == null
                            ? TextButton(
                                onPressed: busy ? null : () => associate(e),
                                child: const Text('Elegir JSON'),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: busy
            ? [
                TextButton(
                  onPressed: stop
                      ? null
                      : () {
                          setState(() {
                            stop = true;
                            message = 'Cancelando… Se conservan las publicaciones ya iniciadas.';
                          });
                          try {
                            cancel?.createSync();
                          } catch (e) {
                            setState(() => message = '$e');
                          }
                        },
                  child: const Text('Cancelar lote'),
                ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cerrar'),
                ),
                if (pending.any((e) => e.error != null || e.preview == null))
                  TextButton(
                    onPressed: () => preview(
                      pending
                          .where((e) => e.error != null || e.preview == null)
                          .toList(),
                    ),
                    child: const Text('Revalidar fallidas y pendientes'),
                  ),
                FilledButton(
                  onPressed:
                      collection.trim().isEmpty ||
                          !pending.any((e) => e.preview != null)
                      ? null
                      : publish,
                  child: const Text(
                    'Importar pendientes y reintentar fallidas',
                  ),
                ),
              ],
      ),
    );
  }
}
