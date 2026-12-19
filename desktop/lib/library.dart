import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

Future<String?> pickBackup(String label, {bool zipOnly = false}) async {
  final file = await openFile(
    confirmButtonText: label,
    acceptedTypeGroups: [
      XTypeGroup(
        label: 'Copia FM-1',
        extensions: zipOnly ? ['zip'] : ['zip', 'bin'],
      ),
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
  final manifest = await run(['verify', path]);
  if (context.mounted) await report(context, 'Integridad verificada', manifest);
}

Future<void> compare(BuildContext context) async {
  final current = await pickBackup('1 · Elegir captura actual', zipOnly: true);
  if (current == null) return;
  final backup = await pickBackup('2 · Elegir copia anterior', zipOnly: true);
  if (backup == null) return;
  final data = jsonDecode(await run(['simulate', current, backup]));
  final sectors = data['sectores'] as List;
  String song(Json info) =>
      '${info["modo"]} · ${info["bpm"]} BPM · ${info["duracion_segundos"]} s';
  if (context.mounted) {
    await report(
      context,
      'Simulación local · Sin escritura',
      [
        'Actual: ${song(data["antes"])}',
        'Con la copia: ${song(data["despues"])}',
        '${sectors.length} sectores · ${data["bytes_distintos"]} bytes distintos',
        for (final sector in sectors)
          '${sector["region"]} · 0x${sector["inicio"].toRadixString(16)} · ${sector["bytes"]} bytes',
        '\nIncluye los ajustes y los datos de usuario. No se envía nada al FM-1.',
      ].join('\n'),
    );
  }
}

Future<void> collect(BuildContext context) async {
  final path = await pickBackup('Añadir a biblioteca');
  if (path == null) return;
  final root = await getDirectoryPath(confirmButtonText: 'Elegir biblioteca');
  if (root == null || !context.mounted) return;
  var name = 'FM-1';
  final collection = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Nombre de colección'),
      content: TextFormField(
        initialValue: name,
        onChanged: (v) => name = v,
        decoration: const InputDecoration(
          helperText: 'Letras, números, guion o guion bajo',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, name.trim()),
          child: const Text('Añadir copia'),
        ),
      ],
    ),
  );
  if (collection == null) return;
  final result = await run(['library', 'add', root, collection, path]);
  if (context.mounted) await report(context, 'Biblioteca', result);
}

Future<String?> browse(BuildContext context) async {
  final root = await getDirectoryPath(confirmButtonText: 'Abrir biblioteca');
  if (root == null) return null;
  // The CLI reports a nonzero exit for a partially damaged collection but
  // still prints a complete catalog, including per-entry errors.
  final result = await Process.run(cli, ['library', 'list', root]);
  if (result.stdout.toString().trim().isEmpty) throw Exception(result.stderr);
  final rows = jsonDecode(result.stdout) as List;
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Biblioteca · ${rows.length} copias'),
      content: SizedBox(
        width: 600,
        child: rows.isEmpty
            ? const Text('Usa «Añadir copia» para crear una colección.')
            : ListView.builder(
                shrinkWrap: true,
                itemCount: rows.length,
                itemBuilder: (_, i) {
                  final row = rows[i], path = row['archivo'] as String;
                  final info = row['contenido'],
                      error = row['error'] ?? info?['no_disponible'];
                  final name = File(path).parent.uri.pathSegments
                      .where((p) => p.isNotEmpty)
                      .last;
                  final hash = path.split('/').last;
                  return ListTile(
                    leading: Icon(
                      error == null
                          ? Icons.verified_outlined
                          : Icons.warning_amber,
                    ),
                    title: Text(
                      '$name · ${hash.substring(0, hash.length.clamp(0, 12))}',
                    ),
                    subtitle: Text(
                      error ??
                          '${info["modo"]} · ${info["bpm"]} BPM · ${info["compas"]} · ${info["duracion_segundos"]} s',
                    ),
                    onTap: error == null
                        ? () => Navigator.pop(ctx, path)
                        : null,
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}
