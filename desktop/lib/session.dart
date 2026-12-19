import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

final cli = '${File(Platform.resolvedExecutable).parent.path}/fm1-h1';

Future<String> run(List<String> args) async {
  final result = await Process.run(cli, args);
  if (result.exitCode != 0) throw Exception(result.stderr.toString().trim());
  return result.stdout as String;
}

// Each successful command creates a new, recoverable revision. Never use
// the user's original as a mutable working file.
class Session {
  Session(this.source, this.dir);
  final String source;
  final Directory dir;
  final history = <String>[];
  int index = -1, serial = 0;
  Json info = {};
  String get path => history[index];
  Json get music => info['music'];
  String get next =>
      '${dir.path}/${(serial++).toString().padLeft(5, '0')}.json';

  static Future<Session> open(String source) async {
    final root = Directory(
      '${Platform.environment['HOME']!}/.local/share/fm1-companion',
    );
    await root.create(recursive: true);
    final session = Session(source, await root.createTemp('session-'));
    await session.append(
      source.endsWith('.json') ? 'save' : 'project',
      source,
      [],
    );
    return session;
  }

  Future<Json> inspect(String file) async =>
      jsonDecode(await run(['editor-info', file]));

  Future<void> jump(int i) async {
    info = await inspect(history[i]);
    index = i;
  }

  Future<void> append(String command, String input, List<String> args) async {
    final out = next;
    await run([command, input, out, ...args]);
    info = await inspect(out);
    history.removeRange(index + 1, history.length);
    history.add(out);
    index++;
  }

  Future<void> edit(String op, List<String> args) => append(op, path, args);
  Future<void> revise(Json change) => edit('revise', [
    jsonEncode([change]),
  ]);
}
