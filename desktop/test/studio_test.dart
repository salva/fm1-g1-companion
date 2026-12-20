import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fm1_companion/main.dart' as app;
import 'package:fm1_companion/help.dart';

import 'editor_test.dart' show Fixture;

void main() {
  test('diagnostics do not include paths or instrument data', () {
    final s = Fixture();
    final report = diagnostic('/home/name/file.json', s, '/home/name');
    expect(report, isNot(contains('demo.json')));
    expect(report, isNot(contains('COZY')));
    expect(report, isNot(contains('/home')));
  });
  testWidgets(
    'whole window: seek is not selection, export shortcut, recovery menu and compact mode',
    (tester) async {
      final s = Fixture();
      s.revisions.add({'parent': null});
      s.info.addAll({
        'modo': 'STEP',
        'bpm': 120,
        'compas': '4/4',
        'duracion_segundos': 8.0,
        'SONG': {
          'capas_por_parte': [
            [1],
            [],
          ],
        },
        'delivery': {
          'engine': '144e131',
          'pcm_bytes': 2116800,
          'wav_supported': true,
          'midi': <String, dynamic>{
            'tracks': 2,
            'attacks': 5,
            'retriggers': 0,
            'rounded_events': 0,
            'reused_channels': 0,
          },
        },
      });
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(home: app.Studio(null, openSession: s)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ir al inicio o a una parte'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Parte 2 · 00:04'));
      await tester.pumpAndSettle();
      expect(find.text('Parte 1 / 2'), findsOneWidget);
      expect(find.textContaining('2/2 ▾'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds:400));
      expect(find.textContaining('5 ataques'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(840, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Biblioteca y copias'));
      await tester.pumpAndSettle();
      expect(find.text('Recuperar capturas'), findsOneWidget);
      expect(s.last, isNull);
      expect(s.command, isNull);
    },
  );
}
