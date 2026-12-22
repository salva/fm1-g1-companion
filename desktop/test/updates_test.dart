import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_test/flutter_test.dart';
import 'package:g1_companion/main.dart' show Studio;
import 'package:g1_companion/updates.dart';
import 'package:material_ui/material_ui.dart';

class _Pending extends FirmwareUpdate {
  _Pending() : super('/job');
  final finish = Completer<void>();
  bool started = false;

  @override
  Future<void> start(
    void Function() refresh, {
    Directory? logRoot,
    Future<Process> Function(List<String>)? spawn,
  }) async {
    started = true;
    await finish.future;
  }
}

void main() {
  test(
    'update and resume preserve paths, both streams and exit status',
    () async {
      final root = await Directory.systemTemp.createTemp('g1-log-');
      addTearDown(() => root.delete(recursive: true));
      const job = '/job with spaces';
      const file = '/file & name.g1update';
      for (final resume in [false, true]) {
        final task = FirmwareUpdate(job, firmware: resume ? null : file);
        final events = <String>[];
        late List<String> arguments;
        await task.start(
          () => events.add(task.status),
          logRoot: root,
          spawn: (args) {
            arguments = args;
            return Process.start('/bin/sh', [
              '-c',
              'echo checking; echo detail >&2; exit ${resume ? 1 : 0}',
            ]);
          },
        );
        expect(arguments, resume ? ['resume', job] : ['update', file, job]);
        expect(events, containsAll(['checking', 'detail']));
        expect(task.verified, !resume);
        final text = await File(task.logPath!).readAsString();
        expect(text, contains(job));
        expect(text, contains('checking'));
        expect(text, contains('detail'));
        expect(text, contains(resume ? 'sin confirmar' : 'verificada'));
      }
    },
  );

  testWidgets('resume needs confirmation and blocks exit until completion', (
    tester,
  ) async {
    final task = _Pending();
    await tester.pumpWidget(
      MaterialApp(
        home: Studio(
          null,
          chooseUpdate: ({required bool resume}) async => resume ? task : null,
        ),
      ),
    );
    await tester.tap(find.byTooltip('Biblioteca y copias'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reanudar actualización'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(task.started, isFalse);
    await tester.tap(find.text('Reanudar y escribir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(task.started, isTrue);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.cancel);
    task.finish.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Actualización sin confirmar'), findsOneWidget);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
  });
}
