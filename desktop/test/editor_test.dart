import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:fm1_companion/knob.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fm1_companion/editor.dart';
import 'package:fm1_companion/session.dart';

class Fixture extends Session {
  Fixture() : super('demo.json', Directory.current) {
    index = 0;
    history.add(source);
    info = {
      'pasos_activos': 8,
      'loop_notes': <Json>[],
      'notas_bucle': 0,
      'notas_STEP': 0,
      'palette': [
        {'part': 1, 'name': 'COZY 1'},
      ],
      'music': {
        'mode': 'step',
        'loop_ticks': 96,
        'meter': [4, 4],
        'events': [],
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
  testWidgets('shortening STEP warns about hidden notes before committing', (
    tester,
  ) async {
    final s = Fixture();
    s.info['step_options'] = {
      'bars': {'1': 8, '2': 16},
    };
    s.info['pasos_activos'] = 16;
    s.music['bars'] = 2;
    s.music['steps'] = [
      <String, dynamic>{
        'note': 72,
        'velocity': 64,
        'layer': 2,
        'step': 15,
        'slot': 1,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Editor(s, (task) => task()))),
    );
    await tester.tap(find.text('Pasos · STEP'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('ocultarán 1'), findsOneWidget);
    expect(s.command, isNull);
    await tester.tap(find.text('Acortar'));
    await tester.pumpAndSettle();
    expect(s.command, ['sequence', '--bars', '1']);
  });
  testWidgets(
    'keyboard list resolves sorted attacks to one-based event IDs at large text',
    (tester) async {
      final s = Fixture();
      s.music['mode'] = 'loop';
      s.music['events'] = [
        {'tick': 42, 'note': 60, 'on': false, 'velocity': 0, 'layer': 1},
        {'tick': 12, 'note': 60, 'on': true, 'velocity': 85, 'layer': 1},
      ];
      s.info['loop_notes'] = [
        <String, dynamic>{
          'event': 2,
          'release': 1,
          'tick': 12,
          'note': 60,
          'velocity': 85,
          'layer': 1,
          'duration': 30,
        },
      ];
      await tester.binding.setSurfaceSize(const Size(840, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(body: Editor(s, (task) => task())),
          ),
        ),
      );
      await tester.tap(find.text('Notas · LOOP'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lista de eventos'));
      await tester.pumpAndSettle();
      final attack = find.textContaining('12 · ON');
      await tester.ensureVisible(attack);
      await tester.pumpAndSettle();
      await tester.tap(attack);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Borrar'));
      await tester.pumpAndSettle();
      expect(s.last, {'op': 'delete_note', 'layer': 1, 'event': 2});
    },
  );
  testWidgets(
    'wide inspector edits the selected channel, compact view retains it',
    (tester) async {
      final session = Fixture();
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.tap(find.text('2 · COZY 1').last);
      await tester.pumpAndSettle();
      expect(find.text('Capa 2 · Sonido'), findsOneWidget);
      final knob = find.byType(Knob).first;
      final gesture = await tester.startGesture(tester.getCenter(knob));
      await gesture.moveBy(const Offset(0, -25));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -14));
      await tester.pump();
      expect(session.last, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(session.last, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(session.last, {
        'op': 'mix',
        'layer': 2,
        'knobs': [11, 20, 30, 40],
      });
      await tester.binding.setSurfaceSize(const Size(720, 580));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sonido'));
      await tester.pumpAndSettle();
      expect(find.text('Capa 2 · Sonido'), findsOneWidget);
      await tester.tap(find.text('Mezcla'));
      await tester.pumpAndSettle();
      expect(find.text('FX · Mezcla completa'), findsOneWidget);
    },
  );
  testWidgets(
    'STEP slot preserves owner and original values when changing velocity',
    (tester) async {
      final session = Fixture();
      session.music['steps'] = [
        <String, dynamic>{
          'note': 72,
          'velocity': 64,
          'layer': 2,
          'step': 0,
          'slot': 1,
        },
      ];
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.tap(find.text('Pasos · STEP'));
      await tester.pumpAndSettle();
      final slot = find.text('72\nC2');
      await tester.ensureVisible(slot);
      await tester.pumpAndSettle();
      await tester.tap(slot);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, '89');
      await tester.tap(find.text('Sustituir'));
      await tester.pumpAndSettle();
      expect(session.command, [
        'step',
        '--step',
        '1',
        '--slot',
        '2',
        '--note',
        '72',
        '--velocity',
        '89',
        '--layer',
        '2',
      ]);
    },
  );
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
      await tester.tap(find.text('Notas · LOOP'));
      await tester.pumpAndSettle();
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
      final bar = find.byTooltip('Do4 · velocidad 85 · tick 12');
      await tester.ensureVisible(bar);
      await tester.pumpAndSettle();
      await tester.tap(bar);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, '99');
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(session.last?['event'], 7);
      expect(session.last?['velocity'], 99);
    },
  );
  testWidgets('STEP page and velocity view survive a revision and undo', (
    tester,
  ) async {
    final session = Fixture();
    session.info['pasos_activos'] = 32;
    session.music['steps'] = [
      <String, dynamic>{
        'note': 62,
        'velocity': 73,
        'layer': 1,
        'step': 16,
        'slot': 0,
      },
    ];
    Future<void> draw() async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.pumpAndSettle();
    }

    await draw();
    await tester.tap(find.text('Pasos · STEP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17–32'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver velocidad'));
    await tester.pumpAndSettle();
    session.history.add('revision.json');
    session.index = 1;
    session.music['steps'][0]['velocity'] = 98;
    await draw();
    expect(find.text('98\nC1'), findsOneWidget);
    session.index = 0;
    session.music['steps'][0]['velocity'] = 73;
    await draw();
    expect(find.text('73\nC1'), findsOneWidget);
    expect(session.command, isNull);
  });
  testWidgets(
    'same instrument on two layers: keep the selected layer for SONG and STEP',
    (tester) async {
      final session = Fixture();
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.tap(find.text('2 · COZY 1').last);
      await tester.pumpAndSettle();
      expect(session.last, isNull);
      await tester.tap(find.byTooltip('Capa 2 · Parte 2 · Excluida'));
      await tester.pumpAndSettle();
      expect(session.last, {'op': 'toggle', 'section': 2, 'layer': 2});
      await tester.tap(find.text('Pasos · STEP'));
      await tester.pumpAndSettle();
      final add = find.bySemanticsLabel('Paso 1 · Posición 1 · Vacía');
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Añadir'));
      await tester.pumpAndSettle();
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
  testWidgets(
    'browsing inactive LOOP and cancelling activation never edits the song',
    (tester) async {
      final session = Fixture();
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Editor(session, (task) => task()))),
      );
      await tester.tap(find.text('Notas · LOOP'));
      await tester.pumpAndSettle();
      expect(find.text('Sólo consulta'), findsOneWidget);
      await tester.tap(find.text('Activar LOOP para editar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(session.command, isNull);
      expect(session.last, isNull);
    },
  );
}
