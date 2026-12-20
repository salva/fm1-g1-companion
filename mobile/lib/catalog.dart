import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'abi.dart';
import 'library.dart';
import 'session.dart';

String _date(Take t) {
  final d = t.imported;
  if (d == null) return 'Fecha desconocida';
  return '${d.day}/${d.month}/${d.year}';
}

String _error(Object e) => switch (e) {
  MissingTake() =>
    'La huella no coincide. Importa otra versión o elige la copia original.',
  AbiError() => e.toString(),
  _ => 'No se pudo completar la operación. Comprueba el espacio y elige un archivo local.',
};

class CatalogView extends StatefulWidget {
  final Library library;
  final List<File> files;
  final File? current;
  final bool busy;
  final void Function(File?) open;
  final Future<void> Function() refresh;
  final void Function(File) backup;
  const CatalogView({
    super.key,
    required this.library,
    required this.files,
    required this.current,
    required this.busy,
    required this.open,
    required this.refresh,
    required this.backup,
  });
  @override
  State<CatalogView> createState() => _CatalogState();
}

class _CatalogState extends State<CatalogView> {
  final search = TextEditingController();
  final filters = <String, String>{};
  bool working = false;
  bool get busy => working || widget.busy;
  Library get lib => widget.library;
  List<Take> get all =>
      [...widget.files, ...lib.missing].map(lib.take).toList();
  static const keyName = 'fm1-library-search';
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final saved = PageStorage.maybeOf(context)
        ?.readState(context, identifier: keyName);
    if (saved is (String, Map<String, String>) &&
        search.text.isEmpty &&
        filters.isEmpty) {
      search.text = saved.$1;
      filters.addAll(saved.$2);
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void change([VoidCallback? update]) {
    setState(update ?? () {});
    PageStorage.maybeOf(context)?.writeState(context, (
      search.text,
      Map<String, String>.of(filters),
    ), identifier: keyName);
  }

  void clear() => change(() {
    search.clear();
    filters.clear();
  });
  void notice(String text, {VoidCallback? undo}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: undo == null
              ? null
              : SnackBarAction(label: 'Deshacer', onPressed: undo),
        ),
      );
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => working = true);
    try {
      await task();
    } catch (e) {
      notice(_error(e));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> info(String title, String body) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SelectableText(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
  Future<String?> ask(String label, [String? initial]) {
    var text = initial ?? '';
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(label),
        content: TextFormField(
          initialValue: text,
          maxLength: 80,
          autofocus: true,
          onChanged: (s) => text = s,
          onFieldSubmitted: (s) => Navigator.pop(c, s.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  Future<void> pair([Take? previous]) async {
    final file = await showDialog<File>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PairDialog(lib, previous),
    );
    if (file == null || !mounted) return;
    await widget.refresh();
    if (mounted &&
        !widget.busy &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      widget.open(file);
    }
  }

  Future<void> action(Take t, String option) async {
    final f = t.file;
    switch (option) {
      case 'Nombre':
        final name = await ask('Nombre de la toma', t.title);
        if (name != null && name.isNotEmpty) lib.label(f, title: name);
      case 'Añadir a colección':
        final group = await ask('Nombre de colección');
        if (group != null && group.isNotEmpty) {
          lib.label(f, collections: {...t.collections, group});
        }
      case 'Relocalizar':
        if (t.paired) return pair(t);
        final selection = await FilePicker.pickFiles();
        if (selection.isEmpty) return;
        final picked = selection.single;
        await lib.importFile(
          picked.name,
          picked.readAsByteStream(),
          relocate: t,
        );
        if (mounted) await widget.refresh();
      case 'Origen e integridad':
        final data = t.receipt;
        await info(
          'Toma ${t.shortId}',
          [
            t.title,
            t.id,
            'Original: ${data['original'] ?? 'Desconocido'}',
            if (t.paired) 'Metadatos: ${data['metadata']}',
            'Captura: fecha desconocida',
            if (t.hash != null)
              '${data['origin']}: ${DateTime.parse(data['at']).toLocal()}',
            'Integridad local: ${t.status}',
            if (t.hash != null) 'SHA-256 local: ${t.hash}',
            'La huella detecta cambios. No autentica el origen.',
          ].join('\n\n'),
        );
      case 'Verificar copia':
        final check = await lib.checkImage(f);
        if (mounted) {
          await info('Toma ${t.shortId} · Imagen', check.description);
        }
      case 'Comparar imágenes':
        final other = await showSimpleDialog(t);
        if (other == null) return;
        final equal = await lib.sameImage(f, other.file);
        if (mounted) {
          await info(
            equal ? 'Imágenes idénticas' : 'Imágenes diferentes',
            '${t.title} · ${t.shortId}\n${other.title} · ${other.shortId}\n\nComparación por SHA-256 de la memoria, sin incluir el contenedor.',
          );
        }
      case 'Guardar copia privada…':
        widget.backup(f);
      default:
        final group = option.substring('Quitar de '.length);
        lib.label(f, collections: {...t.collections}..remove(group));
        notice(
          'Se quitó de $group. La toma sigue aquí.',
          undo: () {
            if (!mounted) return;
            try {
              lib.label(f, collections: {...lib.take(f).collections, group});
              setState(() {});
            } catch (e) {
              notice(_error(e));
            }
          },
        );
    }
  }

  Future<Take?> showSimpleDialog(Take t) => showDialog<Take>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('Comparar con'),
      children: [
        for (final other in images(t))
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, other),
            child: Text('${other.title} · ${other.shortId}'),
          ),
      ],
    ),
  );
  Iterable<Take> images(Take t) =>
      all.where((o) => o.intact && o.type != 'JSON' && t.id != o.id);
  Widget row(Take t) {
    final selected = widget.current?.path == t.file.path;
    final image = t.type != 'JSON' && t.intact;
    return Material(
      color: selected ? const Color(0xffd9eee8) : Colors.white,
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.only(
          start: 16,
          end: 4,
          top: 4,
          bottom: 4,
        ),
        selected: selected,
        selectedColor: const Color(0xff00695c),
        title: Text(
          t.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          [
            '${t.type} · ${t.shortId}',
            '${t.imported == null ? '' : 'Importada '}${_date(t)} · ${t.status}',
            if (t.collections.isNotEmpty) t.collections.join(' · '),
          ].join('\n'),
        ),
        onTap: busy || t.status == 'Ausente' ? null : () => widget.open(t.file),
        trailing: PopupMenuButton<String>(
          enabled: !busy,
          tooltip: 'Opciones de ${t.shortId}',
          onSelected: (s) => run(() => action(t, s)),
          itemBuilder: (_) => [
            for (final name in [
              'Origen e integridad',
              if (t.hash != null) ...[
                'Nombre',
                'Añadir a colección',
                for (final g in t.collections) 'Quitar de $g',
                if (!t.intact) 'Relocalizar',
              ],
              if (image) ...[
                'Verificar copia',
                if (images(t).isNotEmpty) 'Comparar imágenes',
                'Guardar copia privada…',
              ],
            ])
              PopupMenuItem(value: name, child: Text(name)),
          ],
        ),
      ),
    );
  }

  Widget filter(String key, Iterable<String> values) {
    final selected = filters[key];
    return PopupMenuButton<String>(
      tooltip: key,
      onSelected: (v) => change(() {
        if (v.isEmpty) {
          filters.remove(key);
        } else {
          filters[key] = v;
        }
      }),
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Text('$key · Todos')),
        for (final v in values.toSet())
          CheckedPopupMenuItem(
            value: v,
            checked: v == selected,
            child: Text(v),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                selected ?? key,
                style: TextStyle(
                  color: selected == null
                      ? const Color(0xff4d5c55)
                      : const Color(0xff00695c),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final takes = all;
    final q = search.text.trim().toLowerCase();
    final visible = takes
        .where(
          (t) =>
              '${t.title} ${t.id} ${t.receipt['original'] ?? ''}'
                  .toLowerCase()
                  .contains(q) &&
              filters.entries.every(
                (e) => switch (e.key) {
                  'Tipo' => t.type == e.value,
                  'Estado' => t.status == e.value,
                  'Fecha' => _date(t) == e.value,
                  _ => t.collections.contains(e.value),
                },
              ),
        )
        .toList();
    final groups = takes.expand((t) => t.collections);
    return ListView.builder(
      key: const PageStorageKey('catalog-list'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      itemCount: visible.length + 1,
      itemBuilder: (context, i) {
        if (i > 0) {
          return Column(
            children: [row(visible[i - 1]), const Divider(height: 1)],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (takes.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  'Trae una toma del FM-1',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.icon(
                  onPressed: busy ? null : () => widget.open(null),
                  icon: const Icon(Icons.add),
                  label: const Text('Importar'),
                ),
                TextButton(
                  onPressed: busy ? null : () => run(pair),
                  child: const Text('Par BIN + JSON'),
                ),
              ],
            ),
            if (working) const LinearProgressIndicator(),
            if (takes.isEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'Proyecto JSON, captura ZIP o imagen BIN · hasta 4 MiB. Se guarda una copia privada en este dispositivo. Desinstalar la app puede borrar tus copias.',
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => info(
                    'Primera copia',
                    'Elige un archivo local. Si tienes los metadatos de M-Flasher, importa el par explícitamente. Conserva el original en otro soporte. Un bucle no sustituye la memoria completa.',
                  ),
                  child: const Text('Primera copia'),
                ),
              ),
            ] else ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: search,
                onChanged: (_) => change(),
                decoration: InputDecoration(
                  labelText: 'Buscar por nombre o ID',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () => change(search.clear),
                          icon: const Icon(Icons.close),
                        ),
                  border: const OutlineInputBorder(),
                ),
              ),
              Wrap(
                children: [
                  filter('Tipo', takes.map((t) => t.type)),
                  filter('Estado', takes.map((t) => t.status)),
                  filter('Fecha', takes.map(_date)),
                  if (groups.isNotEmpty || filters.containsKey('Colección'))
                    filter('Colección', groups),
                ],
              ),
              if (visible.isEmpty) ...[
                const Text('Sin coincidencias'),
                TextButton(
                  onPressed: clear,
                  child: const Text('Limpiar búsqueda y filtros'),
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}

class _PairDialog extends StatefulWidget {
  final Library lib;
  final Take? previous;
  const _PairDialog(this.lib, this.previous);
  @override
  State<_PairDialog> createState() => _PairState();
}

class _PairState extends State<_PairDialog> {
  final parts = <String, PlatformFile>{};
  bool busy = false;
  String? error;
  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) error = _error(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose(String ext) async {
    final result = await FilePicker.pickFiles();
    if (result.isEmpty) return;
    if (result.single.extension?.toLowerCase() != ext) {
      throw ImportError('Elige un archivo .$ext.');
    }
    parts[ext] = result.single;
  }

  Future<void> confirm() async {
    final bin = parts['bin']!, json = parts['json']!;
    final file = await widget.lib.importFile(
      bin.name,
      bin.readAsByteStream(),
      metadata: json.name,
      sidecar: json.readAsByteStream(),
      relocate: widget.previous,
      confirm: (check) async {
        if (!mounted) return false;
        return await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                scrollable: true,
                title: Text(
                  check.error == null
                      ? 'Confirmar asociación'
                      : 'Par no válido',
                ),
                content: SelectableText(
                  '${bin.name}\n${json.name}\n\n${check.description}',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Cambiar'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(
                      check.error == null
                          ? 'Confirmar'
                          : 'Conservar sin validar',
                    ),
                  ),
                ],
              ),
            ) ??
            false;
      },
    );
    if (mounted) Navigator.pop(context, file);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        widget.previous == null ? 'Par BIN + JSON' : 'Relocalizar par',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final ext in ['bin', 'json']) ...[
            Text(ext == 'bin' ? 'Imagen BIN' : 'Metadatos JSON de M-Flasher'),
            if (parts[ext] != null) Text(parts[ext]!.name),
            TextButton(
              onPressed: busy ? null : () => run(() => choose(ext)),
              child: Text(parts[ext] == null ? 'Elegir' : 'Cambiar'),
            ),
          ],
          if (error != null) Text(error!),
          if (busy) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: busy || parts.length != 2 ? null : () => run(confirm),
          child: const Text('Revisar'),
        ),
      ],
    ),
  );
}
