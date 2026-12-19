import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fm1_companion/editor.dart';
import 'package:fm1_companion/session.dart';

class Fixture extends Session {
  Fixture() : super('demo.json', Directory.current) {
    index = 0;
    history.add(source);
    info = {
      'pasos_activos': 8,
      'palette': [
        {'part': 1, 'name': 'COZY 1'},
      ],
      'music': {
        'mode': 'step',
        'bars': 1,
        'step_grid': 0,
        'steps': [],
        'tempo': 120,
        'swing': 0,
        'arrangement': {
          'parts': [
            [1],
            [],
          ],
          'enabled': true,
          'known_layers': [1, 2],
        },
        'layers_enabled': true,
        'layers': [
          for (final id in [1, 2])
            {
              'id': id,
              'part': 1,
              'instrument': 'COZY 1',
              'mute': false,
              'solo': false,
              'attenuation': 0,
              'knobs': [10, 20, 30, 40],
              'adsr': [0, 10, 20, 30],
              'lfo': [0, 40, 50, 0],
            },
        ],
      },
    };
  }
  Json? last;
  List<String>? command;
  @override
  Future<void> revise(Json change) async {
    last = change;
  }

  @override
  Future<void> edit(String op, List<String> args) async {
    command = [op, ...args];
  }
}

void main() {
  testWidgets(
    'LOOP note editor validates the release and targets the original attack',
    (tester) async {
      final session = Fixture();
      session.music['mode'] = 'loop';
      session.music['loop_ticks'] = 96;
      session.info['loop_notes'] = [
        <String, dynamic>{
          'layer': 1,
          'event': 7,
          'release': 8,
          'tick': 12,
          'duration': 30,
          'velocity': 85,
          'note': 60,
        },
      ];
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      final note = find.byTooltip('Do4 · tick 12 · 30 ticks · vel. 85');
      await tester.ensureVisible(note);
      await tester.pumpAndSettle();
      await tester.tap(note);
      await tester.pumpAndSettle();
      final duration = find.byType(TextFormField).at(2);
      await tester.enterText(duration, '84');
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(session.last, isNull);
      expect(find.textContaining('antes del tick'), findsOneWidget);
      await tester.enterText(duration, '48');
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(session.last, {
        'op': 'note',
        'event': 7,
        'layer': 1,
        'tick': 12,
        'note': 60,
        'duration': 48,
        'velocity': 85,
      });
    },
  );
  testWidgets(
    'same instrument on two layers: keep the selected layer for SONG and STEP',
    (tester) async {
      final session = Fixture();
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.tap(find.byTooltip('COZY 1 · Parte 2').last);
      await tester.pumpAndSettle();
      expect(session.last, {'op': 'toggle', 'section': 2, 'layer': 2});
      expect(find.text('Capa 2'), findsOneWidget);
      final add = find.text('Añadir · COZY 1');
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      expect(session.command, [
        'step',
        '--step',
        '1',
        '--slot',
        '1',
        '--note',
        '60',
        '--velocity',
        '100',
        '--layer',
        '2',
      ]);
    },
  );
}
