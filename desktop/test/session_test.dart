import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/session.dart';
import 'package:fm1_companion/history.dart';

void main() {
  late Directory root, dir;
  late Session s;
  bool failInspect = false;
  Future<String> invoke(List<String> args) async {
    if (args.first == 'editor-info') {
      if (failInspect) throw const FormatException('invalid project');
      return File(args[1]).readAsString();
    }
    await File(args[2]).writeAsString(
      jsonEncode({
        'music': {'action': args.first},
      }),
    );
    return '';
  }

  setUp(() async {
    failInspect = false;
    root = await Directory.systemTemp.createTemp('fm1-test');
    dir = await root.createTemp('session-');
    s = Session('demo.json', dir, invoke: invoke);
    await s.append('save', s.source, []);
  });
  tearDown(() async => root.delete(recursive: true));
  test('fork keeps both children after restart, stale windows cannot move the head', () async {
    await s.edit('step', []);
    await s.jump(0);
    final old = await Session.readDirectory(dir, invoke: invoke);
    await s.edit('edit', []);
    await expectLater(old.edit('edit', []), throwsStateError);
    final restored = await Session.readDirectory(dir, invoke: invoke);
    expect(restored.index, 2);
    expect(restored.parent, 0);
    await restored.jump(0);
    expect(restored.children, [1, 2]);
    await restored.jump(1);
    expect(restored.music['action'], 'step');
  });
  test(
    'failure after publication leaves independent candidate and old head',
    () async {
      failInspect = true;
      await expectLater(s.edit('step', []), throwsFormatException);
      final scan = await scanSessions(root);
      expect(scan.singleWhere((r) => r.session != null).session!.index, 0);
      final orphan = scan.singleWhere((r) => r.orphan != null).orphan!;
      failInspect = false;
      await s.edit('edit', []);
      expect(s.path, isNot(orphan));
      expect(await File(orphan).exists(), isTrue);
      await s.head.delete();
      final recovered = await Session.readDirectory(dir, invoke: invoke);
      expect(recovered.rebuilt, isTrue);
      expect(recovered.parent, 0);
      await recovered.jump(0);
      expect(recovered.children, [1]);
      await s.head.delete();
      await s.tree.delete();
      expect(
        (await scanSessions(root)).where((r) => r.orphan != null),
        hasLength(3),
      );
    },
  );
  test('modified revision cannot be edited or silently reopened', () async {
    await s.edit('step', []);
    await File(s.path).writeAsString('{}');
    await expectLater(s.edit('edit', []), throwsStateError);
    await expectLater(s.jump(1), throwsStateError);
    await s.jump(0);
    expect(s.index, 0);
  });
}
