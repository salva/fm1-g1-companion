import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'session.dart';

String describe(Session s, int i) {
  final n = s.revisions[i], p = n['parent'];
  final time = DateTime.parse(n['time']).toLocal().toString().substring(0, 16);
  return 'r${i + 1}${p == null ? "" : " ← r${p + 1}"} · ${n["action"]} · $time';
}

Future<int?> chooseRevision(
  BuildContext context,
  Session s, {
  bool redo = false,
}) async {
  final choices = redo
      ? s.children
      : s.history.indexed.map((e) => e.$1).toList().reversed.toList();
  if (redo && choices.length == 1) return choices.single;
  return showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        redo
            ? 'Rehacer · Elige rama'
            : 'Revisiones · ${s.source.split("/").last}',
      ),
      content: SizedBox(
        width: 520,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: choices.length,
          itemBuilder: (_, j) {
            final i = choices[j];
            return ListTile(
              selected: i == s.index,
              leading: Icon(
                i == s.index ? Icons.radio_button_checked : Icons.history,
              ),
              title: Text(describe(s, i)),
              onTap: () => Navigator.pop(ctx, i),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Process.run('xdg-open', [s.dir.path]),
          child: const Text('Ver carpeta'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}

typedef Recovery = ({
  String label,
  String detail,
  Session? session,
  String? orphan,
  DateTime date,
});

Future<List<Recovery>> scanSessions(Directory root) async {
  final results = <Recovery>[];
  if (!await root.exists()) return results;
  await for (final d in root.list(followLinks: false)) {
    if (d is! Directory || !d.path.split('/').last.startsWith('session-')) {
      continue;
    }
    try {
      final known = <String>{};
      if (await File('${d.path}/session.v1').exists() ||
          await File('${d.path}/branches.v1').exists()) {
        try {
          final s = await Session.readDirectory(d);
          results.add((
            label: s.source.split('/').last,
            detail:
                '${s.rebuilt ? "Índice perdido · elige revisión · " : ""}${describe(s, s.index)} · ${s.history.length} revisiones',
            session: s,
            orphan: null,
            date: await (s.rebuilt ? s.tree : s.head).lastModified(),
          ));
          known.addAll(s.history);
        } catch (_) {
          results.add((
            label: 'Índice dañado',
            detail: d.path,
            session: null,
            orphan: null,
            date: (await d.stat()).modified,
          ));
        }
      }
      await for (final f in d.list(followLinks: false)) {
        final name = f.path.split('/').last;
        if (f is File &&
            Session.fileName.hasMatch(name) &&
            !known.contains(f.path)) {
          results.add((
            label: 'Sin índice · ${d.path.split("/").last}/$name',
            detail:
                'Abrir como copia independiente · sin parentesco confirmado',
            session: null,
            orphan: f.path,
            date: await f.lastModified(),
          ));
        }
      }
    } on FileSystemException {
      results.add((
        label: 'Carpeta no disponible',
        detail: d.path,
        session: null,
        orphan: null,
        date: DateTime(1970),
      ));
    }
  }
  return results..sort((a, b) => b.date.compareTo(a.date));
}

Future<Session?> recoverSession(BuildContext context) async {
  final items = await scanSessions(Session.root);
  if (!context.mounted) return null;
  final selected = await showDialog<Recovery>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sesiones locales'),
      content: SizedBox(
        width: 620,
        child: items.isEmpty
            ? const Text('No hay sesiones guardadas.')
            : ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final r = items[i];
                  return ListTile(
                    title: Text(r.label),
                    subtitle: Text(r.detail),
                    onTap: r.session == null && r.orphan == null
                        ? null
                        : () => Navigator.pop(ctx, r),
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
  if (selected == null || !context.mounted) return null;
  final s = selected.session;
  if (s == null) return Session.open(selected.orphan!);
  final i = await chooseRevision(context, s);
  if (i == null) return null;
  await s.jump(i);
  return s;
}
