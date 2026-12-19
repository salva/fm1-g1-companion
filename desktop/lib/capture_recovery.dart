import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'capture.dart';
import 'session.dart';

const firstBackupGuide = '''
Primera copia · sin lectura completa G1

Elige qué toma persistida quieres conservar. Si queda algo pendiente en RAM o no sabes si el acceso externo es seguro, detente. No fuerces el guardado, el reinicio ni la instalación de firmware.

Sólo si ya validaste el acceso en un equipo de prueba: fuera de Companion, realiza dos lecturas físicas independientes sin arrancar entre ambas. Importa las dos, coteja los bytes de las imágenes y verifica otra copia en un segundo soporte. Si difieren o no puedes verificarlo, detente.

El bucle parcial H1 (.syx, mediante «fm1 backup --port PUERTO») no sustituye la imagen. No contiene STEP, mezcla completa ni arreglo. Si falla el CRC, conserva el material aparte como no validado.''';

const _labels = {
  'verified': 'Verificado',
  'pending': 'Durabilidad o verificación pendiente',
  'missing': 'Sin archivo',
  'uncertain': 'Propiedad incierta · no se ha modificado',
};

Future<List<Json>> captureReports() async {
  final root = Directory(
    '${Platform.environment['HOME']!}/.local/share/fm1-companion/transfers-v1',
  );
  final rows = <Json>[];
  if (!await root.exists()) return rows;
  await for (final dir in root.list(followLinks: false)) {
    final id = dir.path.split('/').last;
    if (dir is! Directory || !jobName.hasMatch(id)) continue;
    try {
      rows.add(await recoverCapture(id));
    } catch (_) {
      rows.add({'job': id, 'stage': 'unknown'});
    }
  }
  return rows;
}

/// Return a path only on explicit selection and after a fresh offline check.
Future<String?> recoverCaptures(BuildContext context) async {
  final rows = await captureReports();
  if (!context.mounted) return null;
  final selection = await showDialog<(String, String)>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Recuperar capturas'),
      children: [
        if (rows.isEmpty)
          const ListTile(title: Text('No hay capturas registradas.')),
        for (final row in rows) ...[
          ListTile(
            title: Text(row['job']),
            subtitle: Text(switch (row['stage']) {
              'running' => 'En curso · vuelve a consultar más tarde',
              'unknown' => 'Registro sin confirmar',
              _ => 'FM-1 → este equipo · memoria persistida',
            }),
          ),
          for (final key in ['zip', 'project'])
            if (row[key] case final Json item)
              ListTile(
                title: Text(
                  '${key == 'zip' ? 'ZIP completo' : 'Proyecto JSON'} · ${_labels[item['status']] ?? 'Pendiente'}',
                ),
                subtitle: SelectableText(item['path']),
                trailing: item['status'] == 'verified'
                    ? TextButton(
                        onPressed: () =>
                            Navigator.pop(ctx, (row['job'] as String, key)),
                        child: const Text('Abrir'),
                      )
                    : null,
              ),
        ],
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
  if (selection == null) return null;
  final row = await recoverCapture(selection.$1);
  final Json? file = row[selection.$2];
  if (file?['status'] != 'verified') {
    throw Exception('El archivo cambió; vuelve a comprobarlo.');
  }
  return file!['path'];
}
