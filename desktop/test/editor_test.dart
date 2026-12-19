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
