import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/h1_audio.dart';
import 'package:fm1_companion/session.dart';
import 'package:fm1_companion/transport.dart';
import 'package:material_ui/material_ui.dart';

Json info(int frames, {int pitch = 60}) => {
  'duracion_segundos': frames / sampleRate,
  'SONG': {
    'capas_por_parte': [[], [], []],
  },
  'modo': 'LOOP',
  'compas': '4/4',
  'bpm': 120,
  'notas_bucle': 1,
  'notas_STEP': 0,
  'music': {
    'layers': [
      {
        'id': 5,
        'knobs': [pitch, 50, 50, 50],
      },
    ],
    'events': [
      {'tick': 42, 'note': pitch},
    ],
  },
};

// Independent fixture with Hound's WAVE_FORMAT_EXTENSIBLE header and
// distinct, nonzero low bytes in the left and right channels.
Uint8List wave(int frames) {
  final data = ByteData(68 + frames * 6);
  void tag(int i, String s) => data.buffer.asUint8List().setAll(i, s.codeUnits);
  void word(int i, int v) => data.setUint16(i, v, Endian.little);
  void dword(int i, int v) => data.setUint32(i, v, Endian.little);
  tag(0, 'RIFF');
  dword(4, data.lengthInBytes - 8);
  tag(8, 'WAVEfmt ');
  dword(16, 40);
  word(20, 65534);
  word(22, 2);
  dword(24, 44100);
  dword(28, 264600);
  word(32, 6);
  word(34, 24);
  word(36, 22);
  word(38, 24);
  dword(40, 3);
  data.buffer.asUint8List().setAll(44, [
    1,
    0,
    0,
    0,
    0,
    0,
    16,
    0,
    128,
    0,
    0,
    170,
    0,
    56,
    155,
    113,
  ]);
  tag(60, 'data');
  dword(64, frames * 6);
  for (int i = 68; i < data.lengthInBytes; i++) {
    data.setUint8(i, i);
  }
  return data.buffer.asUint8List();
}

Future<String> render(List<String> args) async {
  expect(args.first, 'export');
  await File(args.last).writeAsBytes(wave(4410));
  return '';
}

void main() {
  test(
    'late export after stop never opens audio, revision clamps cursor',
    () async {
      final pending = Completer<void>();
      var starts = 0;
      final t = Transport(
        command: (args) async {
          await pending.future;
          return render(args);
        },
        open: () {
          starts++;
          throw StateError('late');
        },
      )..bind('A', info(4410));
      addTearDown(t.dispose);
      final playing = t.play();
      expect(t.state, TransportState.preparing);
      t.stop();
      pending.complete();
      await playing;
      expect(starts, 0);
      expect(t.state, TransportState.stopped);
      t.repeat((2000, 3300));
      t.bind('B', info(1000));
      expect(t.position, 1000);
      expect(t.interval, isNull);
      expect(t.active, isFalse);
      t.bind('A', info(4410), reset: true);
      expect(t.position, 0);
    },
  );

  test('pause during process creation sends no PCM and reaps child', () async {
    final pending = Completer<Process>();
    final opening = Completer<void>();
    final t = Transport(
      command: render,
      open: () {
        opening.complete();
        return pending.future;
      },
    )..bind('A', info(4410));
    addTearDown(t.dispose);
    final playing = t.play();
    await opening.future;
    t.pause();
    final sink = await Process.start('cat', []);
    pending.complete(sink);
    await playing;
    expect(await sink.exitCode, isNot(0));
    expect(t.state, TransportState.paused);
    expect(t.position, 0);
  });

  test('close while renderer is running discards late audio and cleans its workspace', () async {
    final writing = Completer<File>();
    final release = Completer<void>();
    var started = false;
    final t = Transport(
      command: (args) async {
        await render(args);
        writing.complete(File(args.last));
        await release.future;
        return '';
      },
      open: () {
        started = true;
        throw StateError('late');
      },
    )..bind('A', info(4410));
    final job = t.play();
    final wav = await writing.future;
    t.dispose();
    release.complete();
    await job;
    expect(started, isFalse);
    expect(await wav.exists(), isFalse);
  });

  test(
    'seek sends exact packed samples, A → B failure → A re-renders',
    () async {
      final dir = await Directory.systemTemp.createTemp('fm1-test-');
      addTearDown(() => dir.delete(recursive: true));
      final calls = <String>[];
      final t = Transport(
        command: (args) async {
          calls.add(args[1]);
          if (args[1] == 'B') throw Exception('motor');
          return render(args);
        },
        open: () => Process.start('dd', [
          'of=${dir.path}/${calls.length}',
          'status=none',
        ]),
      );
      addTearDown(t.dispose);
      for (final name in ['A', 'B', 'A']) {
        t.bind(name, info(4410));
        t.seekPart(2);
        expect(t.part, 2);
        await t.play();
        if (name == 'B') {
          expect(t.error, contains('motor'));
        } else {
          expect(t.state, TransportState.finished, reason: t.error);
          expect(t.position, 4410);
          expect(
            await File('${dir.path}/${calls.length}').readAsBytes(),
            wave(4410).sublist(68 + 1470 * 6),
          );
        }
      }
      expect(calls, ['A', 'B', 'A']);
    },
  );

  test(
    'Linux aplay accepts packed 24-bit H1 on the ALSA null device',
    () async {
      final t = Transport(
        command: render,
        open: () => startPlayer(device: 'null'),
      )..bind('A', info(4410));
      addTearDown(t.dispose);
      await t.play();
      expect(t.state, TransportState.finished, reason: t.error);
    },
    skip: !File('/usr/bin/aplay').existsSync(),
  );

  test(
    'loop clock, pause and seek invalidate active output without re-export',
    () async {
      var renders = 0;
      final started = Completer<void>();
      final t =
          Transport(
              command: (args) {
                renders++;
                return render(args);
              },
              open: () => Process.start('cat', []),
            )
            ..bind('A', info(4410))
            ..repeat((1000, 3205));
      addTearDown(t.dispose);
      t.addListener(() {
        if (t.state == TransportState.playing && !started.isCompleted) {
          started.complete();
        }
      });
      final playing = t.play();
      await started.future;
      await Future<void>.delayed(const Duration(milliseconds: 75));
      t.pause();
      final paused = t.position;
      expect(paused, inInclusiveRange(1000, 3204));
      expect(paused, greaterThan(1000));
      await playing;
      expect(t.position, paused);
      t.seek(4000);
      expect(t.interval, isNull);
      t.toggle();
      t.stop();
      expect(t.position, 0);
      expect(renders, 1);
    },
  );

  test('invalid WAV and ALSA errors stay visible, retry permitted', () async {
    var valid = false;
    final t = Transport(
      command: (args) async {
        if (valid) return render(args);
        await File(args.last).writeAsBytes(wave(4410).sublist(0, 70));
        return '';
      },
      open: () => Process.start('false', []),
    )..bind('A', info(4410));
    addTearDown(t.dispose);
    await t.play();
    expect(t.error, contains('incompleto'));
    valid = true;
    await t.play();
    expect(t.error, contains('Sin salida'));
    expect(t.active, isFalse);
  });

  testWidgets('compact transport, local range and stop', (tester) async {
    final t = Transport()..bind('A', info(441000));
    addTearDown(t.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SizedBox(width: 300, child: TransportBar(t))),
      ),
    );
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(t.position, closeTo(220500, 10));
    await tester.tap(find.byTooltip('Repetir escucha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repetir'));
    await tester.pumpAndSettle();
    expect(t.interval, (t.position, 441000));
    await tester.tap(find.byTooltip('Quitar repetición'));
    await tester.pumpAndSettle();
    expect(t.interval, isNull);
    await tester.tap(find.byTooltip('Detener'));
    await tester.pumpAndSettle();
    expect(t.position, 0);
    await tester.tap(find.byTooltip('Ir al inicio o a una parte'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Parte 3 ·'));
    await tester.pumpAndSettle();
    expect(t.part, 3);
  });

  testWidgets(
    'comparison preserves position, resets for shorter B, opens only by request',
    (tester) async {
      String? opened;
      late Completer<void> inspected;
      var pending = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  opened = await compareProjects(
                    context,
                    'A',
                    'B',
                    command: (args) async {
                      expect(args.first, 'editor-info');
                      if (--pending == 0) inspected.complete();
                      return jsonEncode(
                        args.last == 'A'
                            ? info(441000)
                            : info(220500, pitch: 62),
                      );
                    },
                  );
                },
                child: const Text('Comparar'),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        inspected = Completer<void>();
        tester.widget<TextButton>(find.byType(TextButton)).onPressed!();
        await inspected.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('Capa 5 · knobs'), findsOneWidget);
      expect(find.textContaining('note: 60 → 62'), findsOneWidget);
      final t = tester
          .widget<TransportBar>(find.byType(TransportBar))
          .transport;
      t.seek(44100);
      await tester.tap(find.text('Escucha B'));
      await tester.pumpAndSettle();
      expect(t.position, 44100);
      await tester.tap(find.text('Escucha A'));
      await tester.pumpAndSettle();
      t.seek(330750);
      await tester.tap(find.text('Escucha B'));
      await tester.pumpAndSettle();
      expect(t.position, 0);
      expect(find.textContaining('Vuelta al inicio'), findsOneWidget);
      expect(opened, isNull);
      await tester.tap(find.text('Abrir B'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(opened, 'B');
    },
  );
}
