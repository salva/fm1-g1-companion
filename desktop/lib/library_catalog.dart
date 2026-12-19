part of 'library.dart';

Future<List<Json>> _catalog(String root) async =>
    (jsonDecode(await run(['library', 'catalog', root])) as List).cast<Json>();

String _date(dynamic value) {
  if (value is int && value.abs() <= 8640000000000) {
    return DateTime.fromMillisecondsSinceEpoch(
      value * 1000,
      isUtc: true,
    ).toIso8601String();
  }
  return value is String ? value : 'Desconocida';
}

String _status(Json row) => row['error'] != null
    ? 'Dañada'
    : row['origen'] == 'Sin referencia externa'
    ? 'Local sin referencia'
    : 'Verificada';

List<Json> filterTakes(
  List<Json> rows, {
  String query = '',
  String type = '',
  String status = '',
  String collection = '',
  String date = '',
  bool byName = false,
}) {
  final matches = rows.where((r) {
    final groups = (r['colecciones'] as List?) ?? [];
    return (type.isEmpty || type == r['tipo']) &&
        (status.isEmpty || status == _status(r)) &&
        (collection.isEmpty ||
            (collection == 'Sin colección'
                ? groups.isEmpty
                : groups.contains(collection))) &&
        (date.isEmpty ||
            [
              _date(r['captura']),
              _date(r['importada']),
            ].any((d) => d.startsWith(date))) &&
        [
          r['nombre'],
          r['id'],
          r['sha256'],
          r['origen'],
          r['musica'],
          ...groups,
        ].join(' ').toLowerCase().contains(query.trim().toLowerCase());
  }).toList();
  matches.sort(
    (a, b) => byName
        ? '${a["nombre"]}'.compareTo('${b["nombre"]}')
        : ((b['importada'] ?? 0) as int).compareTo(a['importada'] ?? 0),
  );
  return matches;
}

String takeDetails(Json row) {
  final info = row['contenido'];
  return [
    'ID: ${row["id"]}',
    if (row['error'] != null)
      'No verificada · ${row["error"]}'
    else ...[
      '${row["nombre"]} · ${row["tipo"]} · ${row["origen"]}',
      '${row["alcance"] ?? "Proyecto autónomo"} · ${row["perfil"] ?? "H1"}',
      'Captura: ${_date(row["captura"])}',
      'Importada: ${_date(row["importada"])}',
      '${_status(row)}: ${_date(row["verificada"])}',
      'SHA-256: ${row["sha256"]}',
      if (row['fuente'] != null) 'Imagen de origen: ${row["fuente"]}',
      if (row['legado'] != null)
        'Migrada desde ${row["legado"]} · ocasiones anteriores desconocidas',
      'Música: ${row["musica"] ?? "Proyecto"}',
      if (info?['no_disponible'] != null)
        '${info["no_disponible"]}'
      else if (info != null)
        '${info["modo"]} · ${info["bpm"]} BPM · ${info["compas"]} · ${info["duracion_segundos"]} s\nCapas: ${info["capas"]?.length} · Notas LOOP: ${info["notas_bucle"]} · STEP: ${info["notas_STEP"]}',
      if (row['actual'] != null)
        'Detalles técnicos · ${const JsonEncoder.withIndent("  ").convert(row["actual"])}',
      '${row["archivo"]}',
    ],
  ].join('\n');
}

class _Catalog extends StatefulWidget {
  const _Catalog(this.root, this.onCompare);
  final String root;
  final MusicalComparison? onCompare;
  @override
  State<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<_Catalog> {
  late String root = widget.root;
  List<Json> rows = [];
  final selected = <String>{};
  String query = '',
      type = '',
      status = '',
      collection = '',
      date = '',
      message = '';
  bool byName = false, busy = false;
  final search = TextEditingController(), dates = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    dates.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    task(() => refresh(root));
  }

  Future<void> task(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh(String path) async {
    final data = await _catalog(path);
    if (!mounted) return;
    if (path == root && rows.isNotEmpty && data.isEmpty) {
      throw StateError(
        'Ya no aparecen las tomas. Localiza la biblioteca o cambia de raíz.',
      );
    }
    final errors = data.where((r) => r['error'] != null).length;
    setState(() {
      rows = data;
      root = path;
      selected.clear();
      if (!collections.contains(collection)) collection = '';
      message =
          '${data.length - errors} verificadas · $errors faltantes o con conflictos';
    });
  }

  Set<String> get collections => {
    'Sin colección',
    for (final r in rows) ...(r['colecciones'] as List? ?? []).cast<String>(),
  };

  Future<Json> check(Json r) async =>
      jsonDecode(await run(['library', 'check', root, r['id']]));

  Future<void> migrate({bool confirm = false}) async {
    try {
      final result = (jsonDecode(
        await run(['library', 'migrate', root, if (confirm) '--confirm-move']),
      ) as List).cast<Json>();
      await refresh(root);
      if (mounted) {
        await report(
          context,
          'Migración · ${result.length} entradas',
          result.isEmpty
              ? 'Sin ZIP heredados'
              : result
                    .map(
                      (r) =>
                          '${r["legado"]} · ${r["error"] ?? (r["existente"] == true ? "Ya migrada" : "Migrada")}',
                    )
                    .join('\n'),
        );
      }
    } catch (e) {
      if (!mounted || confirm || !'$e'.contains('--confirm-move')) rethrow;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Es la misma raíz trasladada?'),
          content: Text(root),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Conservar identidad'),
            ),
          ],
        ),
      );
      if (ok == true) await migrate(confirm: true);
    }
  }

  Future<void> label(Json row, String flag, String value) async {
    await run([
      'library',
      'label',
      root,
      row['id'],
      '--version',
      '${row["version"]}',
      flag,
      value,
    ]);
    await refresh(root);
    if (flag == '--remove' && mounted) {
      final undo = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Referencia retirada de $value'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Deshacer'),
            ),
          ],
        ),
      );
      if (undo == true) {
        await label({...row, 'version': row['version'] + 1}, '--add', value);
      }
    }
  }

  Future<void> detail(Json r) async {
    final sound =
        r['error'] == null && r['contenido']?['no_disponible'] == null;
    final image = r['tipo'] != 'json';
    String name = r['nombre'] ?? '', group = '';
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ficha de biblioteca'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(takeDetails(r)),
                if (r['error'] == null) ...[
                  TextFormField(
                    initialValue: name,
                    onChanged: (s) => name = s,
                    decoration: const InputDecoration(labelText: 'Nombre'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, 'name'),
                    child: const Text('Renombrar'),
                  ),
                  TextField(
                    onChanged: (s) => group = s,
                    decoration: const InputDecoration(
                      labelText: 'Colección nueva o existente',
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, 'add'),
                    child: const Text('Añadir referencia'),
                  ),
                  for (final g in r['colecciones'])
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, 'remove:$g'),
                      child: Text('Retirar de $g'),
                    ),
                  if (image)
                    const Text(
                      'Paquete: cancion.mid y cancion.wav del modo activo · loop.mid y loop.syx del bucle bruto.',
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'check'),
            child: const Text('Verificar'),
          ),
          if (r['error'] != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'locate'),
              child: const Text('Localizar paquete'),
            ),
          if (r['error'] == null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'copy'),
              child: const Text('Copiar a otro soporte (privado)'),
            ),
          if (sound && image) ...[
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'project'),
              child: const Text('Extraer proyecto'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'extract'),
              child: const Text('Extraer paquete'),
            ),
          ],
          if (r['musica'] == 'Parcial')
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'partial'),
              child: const Text('Extraer componentes'),
            ),
          if (sound)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'open'),
              child: const Text('Abrir'),
            ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'name') return label(r, '--name', name.trim());
    if (action == 'add') return label(r, '--add', group.trim());
    if (action.startsWith('remove:')) {
      return label(r, '--remove', action.substring(7));
    }
    if (action == 'locate') {
      final file = await openFile();
      if (file != null) {
        await run(['library', 'locate', root, r['id'], file.path]);
        await refresh(root);
      }
      return;
    }
    if (action == 'check') {
      await refresh(root);
      if (mounted) {
        await report(
          context,
          'Verificación',
          takeDetails(rows.firstWhere((v) => v['id'] == r['id'])),
        );
      }
      return;
    }
    final checked = await check(r);
    if (!mounted) return;
    if (action == 'open') {
      Navigator.pop(context, checked['archivo']);
      return;
    }
    final ext = action == 'project' || !image ? 'json' : 'zip';
    final file = await getSaveLocation(
      suggestedName: action == 'copy' ? 'copia-privada.$ext' : 'cancion.$ext',
    );
    if (file == null) return;
    final path = file.path.endsWith('.$ext') ? file.path : '${file.path}.$ext';
    if (action == 'copy') {
      await run(['library', 'copy', root, r['id'], path]);
      message = 'Copia privada reabierta y verificada: $path';
      return;
    }
    message = await run(
      action == 'partial'
          ? ['songs', 'extract', checked['archivo'], 'actual', path]
          : [action, checked['archivo'], path],
    );
  }

  Future<void> compareSelected({
    bool second = false,
    bool musical = false,
  }) async {
    final pair = [
      for (final id in selected) rows.firstWhere((r) => r['id'] == id),
    ];
    final a = await check(pair.first), b = await check(pair.last);
    if (!mounted) return;
    if (musical) {
      final path = await widget.onCompare!(context, a, b);
      if (mounted && path != null) Navigator.pop(context, path);
      return;
    }
    final other = second
        ? await pickBackup('Reabrir en segundo soporte')
        : null;
    if (second && other == null) return;
    final data = jsonDecode(
      await run([
        'library',
        'compare',
        a['archivo'],
        b['archivo'],
        if (other != null) ...['--second', other],
      ]),
    );
    if (mounted) {
      await report(
        context,
        'Comparar imágenes',
        [
          data['identicas'] == true
              ? 'Idénticas'
              : 'Discrepancia · estabilidad pendiente',
          '${data["bytes_distintos"]} bytes distintos',
          if (other != null)
            'Segundo archivo frente a A: ${data["segundo_soporte"] == true ? "idéntico" : "discrepancia"}',
          'Primera copia: se necesitan dos lecturas físicas independientes sin arranque intermedio y otra copia verificada en un segundo soporte. No se puede confirmar su independencia ni el estado de RAM desde estos archivos.',
          'A · ${takeDetails(a)}',
          'B · ${takeDetails(b)}',
        ].join('\n'),
      );
    }
  }

  Widget filter(
    String title,
    String value,
    Iterable<String> values,
    ValueChanged<String> change,
  ) => DropdownButton<String>(
    value: value,
    items: [
      for (final v in ['', ...values])
        DropdownMenuItem(value: v, child: Text(v.isEmpty ? title : v)),
    ],
    onChanged: (s) => setState(() {
      selected.clear();
      change(s!);
    }),
  );

  @override
  Widget build(BuildContext context) {
    final visible = filterTakes(
      rows,
      query: query,
      date: date,
      status: status,
      type: type,
      collection: collection,
      byName: byName,
    );
    final images =
        selected.length == 2 &&
        !rows.any((r) => selected.contains(r['id']) && r['tipo'] == 'json');
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(
          'Biblioteca · $root',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 950,
          height: 600,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => task(() async {
                            final path = await getDirectoryPath();
                            if (path != null) await refresh(path);
                          }),
                    child: const Text('Cambiar raíz'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => task(() => refresh(root)),
                    child: const Text('Reindexar'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => task(() => migrate()),
                    child: const Text('Migrar ZIP antiguos'),
                  ),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => task(() async {
                            await _import(context, root);
                            await refresh(root);
                          }),
                    child: const Text('Importar'),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: search,
                      onChanged: (s) => setState(() {
                        selected.clear();
                        query = s;
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Buscar nombre, origen o huella',
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: dates,
                      onChanged: (s) => setState(() {
                        selected.clear();
                        date = s;
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Captura o importación · AAAA-MM-DD',
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 12,
                children: [
                  filter(
                    'Colección',
                    collection,
                    collections,
                    (s) => collection = s,
                  ),
                  filter('Tipo', type, ['bin', 'zip', 'json'], (s) => type = s),
                  filter('Estado', status, [
                    'Verificada',
                    'Local sin referencia',
                    'Dañada',
                  ], (s) => status = s),
                  TextButton(
                    onPressed: () => setState(() => byName = !byName),
                    child: Text(
                      byName ? 'Orden: nombre' : 'Orden: importación ↓',
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      query = type = status = collection = date = '';
                      search.clear();
                      dates.clear();
                    }),
                    child: const Text('Limpiar filtros'),
                  ),
                ],
              ),
              if (busy) const LinearProgressIndicator(),
              Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
              Expanded(
                child: visible.isEmpty
                    ? const Center(
                        child: Text(
                          'Sin resultados. Limpia filtros, importa o migra una biblioteca anterior.',
                        ),
                      )
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (_, i) {
                          final r = visible[i];
                          final id = r['id'] as String;
                          return ListTile(
                            leading: Checkbox(
                              value: selected.contains(id),
                              onChanged:
                                  busy ||
                                      r['error'] != null ||
                                      (selected.length == 2 &&
                                          !selected.contains(id))
                                  ? null
                                  : (yes) => setState(() {
                                      if (yes == true) {
                                        selected.add(id);
                                      } else {
                                        selected.remove(id);
                                      }
                                    }),
                            ),
                            title: Text(
                              '${r["nombre"] ?? "Entrada dañada"} · ${r["tipo"] ?? "?"} · ${id.substring(0, id.length.clamp(0, 10))} · ${_status(r)}',
                            ),
                            subtitle: Text(
                              r['error'] ??
                                  '${r["origen"]} · ${r["musica"] ?? "Proyecto"} · Captura ${_date(r["captura"])} / Importación ${_date(r["importada"])}',
                            ),
                            onTap: busy ? null : () => task(() => detail(r)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          if (images) ...[
            TextButton(
              onPressed: busy ? null : () => task(() => compareSelected()),
              child: const Text('Comparar imágenes'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => task(() => compareSelected(second: true)),
              child: const Text('Cotejar segundo soporte'),
            ),
          ],
          if (selected.length == 2 && widget.onCompare != null)
            TextButton(
              onPressed: busy
                  ? null
                  : () => task(() => compareSelected(musical: true)),
              child: const Text('Comparar A/B'),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}
