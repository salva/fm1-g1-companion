import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

part 'library_batch.dart';
part 'library_catalog.dart';

Future<String?> pickBackup(String label) async {
  final file = await openFile(
    confirmButtonText: label,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Copia G1', extensions: ['zip']),
    ],
  );
  return file?.path;
}

Future<void> report(BuildContext context, String title, String body) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: SelectableText(body)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}

Future<void> verify(BuildContext context) async {
  final path = await pickBackup('Verificar copia');
  if (path == null) return;
  final info = jsonDecode(await run(['library', 'preview', path]));
  if (context.mounted) {
    await report(
      context,
      'Comprobación · ${DateTime.now().toUtc()}',
      '${info["referencia"] == true ? "Referencia comprobada" : "Sin referencia externa · conserva la huella para futuras comprobaciones"}\nSHA-256: ${info["sha256"]}',
    );
  }
}

Future<void> collect(BuildContext context) async {
  final root = await getDirectoryPath(confirmButtonText: 'Elegir biblioteca');
  if (root == null || !context.mounted) return;
  await _import(context, root);
}

Future<String?> browse(BuildContext context) => browseCatalog(context);

typedef MusicalComparison = Future<String?> Function(BuildContext, Json, Json);

/// Adapts the project-only A/B dialog to takes. Only the original selection
/// escapes the callback; a generated project is private to the audition.
MusicalComparison compareTakeProjects(
  Future<String?> Function(BuildContext, String, String) compareProjects,
) => (context, a, b) async {
  final temp = await Directory.systemTemp.createTemp('g1-ab-');
  try {
    Future<String> project(Json row, String name) async {
      if (row['tipo'] == 'json') return row['archivo'];
      final path = '${temp.path}/$name.json';
      await run(['project', row['archivo'], path]);
      return path;
    }

    if (!context.mounted) return null;
    final compatible = [
      a,
      b,
    ].every((r) => r['contenido']?['no_disponible'] == null);
    final listen = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('A/B · Procedencia'),
        content: SingleChildScrollView(
          child: SelectableText(
            'A · ${takeDetails(a)}\n\nB · ${takeDetails(b)}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          if (compatible)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Comparar música'),
            ),
        ],
      ),
    );
    if (listen != true) return null;
    final left = await project(a, 'A'), right = await project(b, 'B');
    if (!context.mounted) return null;
    final chosen = await compareProjects(context, left, right);
    return chosen == left
        ? a['archivo']
        : chosen == right
        ? b['archivo']
        : null;
  } finally {
    await temp.delete(recursive: true);
  }
};

Future<String?> browseCatalog(
  BuildContext context, {
  MusicalComparison? onCompare,
}) async {
  final root = await getDirectoryPath(confirmButtonText: 'Abrir biblioteca');
  if (root == null || !context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) => _Catalog(root, onCompare),
  );
}
