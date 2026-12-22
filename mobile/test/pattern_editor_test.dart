import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/pattern_editor.dart';
import 'package:material_ui/material_ui.dart';

typedef Json = Map<String, dynamic>;

Json fixture(String mode) => {
  'modo': mode,
  'bpm': 96,
  'swing': 0,
  'compas': '7/8',
  'duracion_segundos': 40,
  'notas_bucle': 2,
  'pasos_activos': 14,
  'ticks_por_paso': 24,
  'step_options': {
    'grid': {'8': 7, '16': 14, '32': 28},
    'bars': {'1': 14, '2': 28, '4': 56, '128': 56},
  },
  'loop_notes': [
    for (int i = 1; i <= 2; i++)
      {
        'event': i,
        'layer': 3,
        'note': 59 + i,
        'tick': 0,
        'duration': 24,
        'release': i == 1 ? null : 4,
        'velocity': 80,
      },
  ],
  'music': {
    'layers_enabled': true,
    'layers': [
      {'id': 3, 'instrument': 'COZY 1'},
    ],
    'step_grid': 1,
    'bars': 1,
    'loop_ticks': 336,
    'events': [
      {'layer': 3, 'note': 60},
      {'layer': 3, 'note': 61},
    ],
    'steps': [
      {'step': 0, 'slot': 7, 'note': 64, 'velocity': 90, 'layer': 3},
      {'step': 55, 'slot': 0, 'note': 127, 'velocity': 80, 'layer': 3},
    ],
  },
};

void main() {
  late List<Json> sent;
  setUp(() => sent = []);
  Future<void> mount(
    WidgetTester t, {
    String mode = 'LOOP',
    String revision = 'r1',
    Json? info,
    double scale = 1,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              PatternEditor(
                info: info ?? fixture(mode),
                layer: info == null ? 3 : 1,
                revision: revision,
                apply: (action, _) => sent.add(action),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester t,
    String label, {
    bool contains = false,
  }) async {
    final f = (contains ? find.textContaining(label) : find.text(label)).last;
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t, String key, String value) async {
    await t.enterText(find.byKey(ValueKey(key)), value);
    await t.pumpAndSettle();
  }

  testWidgets('tempo inválido, giro y retroceso conservan el borrador', (
    t,
  ) async {
    await mount(t);
    await tap(t, 'Tempo y swing');
    await enter(t, 'bpm', '241');
    await tap(t, 'Aplicar');
    expect(find.textContaining('usa 40–240'), findsOneWidget);
    await enter(t, 'bpm', '146');
    await t.binding.setSurfaceSize(const Size(640, 320));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, 'Seguir editando');
    expect(sent, isEmpty);
    await tap(t, 'Aplicar');
    expect(sent.single, {'op': 'sequence', 'bpm': 146, 'swing': 0});
  });

  testWidgets('índices LOOP coincidentes, ambigüedad y zoom sin escritura', (
    t,
  ) async {
    await mount(t);
    await tap(t, 'Notas');
    await t.tap(find.byTooltip('Ampliar'));
    await t.pumpAndSettle();
    expect(find.text('×2.0'), findsOneWidget);
    await tap(t, '#1 ·', contains: true);
    expect(find.text('Editar nota'), findsNothing);
    await tap(t, '#2 ·', contains: true);
    await tap(t, 'Editar nota');
    await enter(t, 'tick', '312');
    await tap(t, 'Aplicar');
    expect(sent, isEmpty);
    await enter(t, 'tick', '48');
    await tap(t, 'Aplicar');
    expect(sent.single, {
      'op': 'revise',
      'changes': [
        {
          'op': 'note',
          'event': 2,
          'layer': 3,
          'tick': 48,
          'duration': 24,
          'note': 61,
          'velocity': 80,
        },
      ],
    });
  });

  testWidgets('insertar con valores iniciales en ambos patrones', (t) async {
    final info = fixture('LOOP');
    info['loop_notes'] = [];
    info['music']['events'] = [];
    info['music']['layers'] = [
      {'id': 1, 'instrument': 'COZY 1'},
    ];
    await mount(t, info: info);
    await tap(t, 'Notas');
    await tap(t, 'Añadir nota');
    await tap(t, 'Aplicar');
    expect(sent.removeLast()['changes'], [
      {
        'op': 'note',
        'layer': 1,
        'tick': 0,
        'duration': 24,
        'note': 60,
        'velocity': 100,
      },
    ]);
    await mount(t, mode: 'STEP', revision: 'r2');
    await tap(t, 'Pasos');
    await tap(t, 'Posición 1 · Libre');
    await tap(t, 'Añadir');
    expect(sent.single, {
      'op': 'step',
      'layer': 3,
      'slot': 1,
      'step': 1,
      'clear': false,
      'note': 60,
      'velocity': 100,
    });
  });

  testWidgets('una revisión nueva invalida el destino de borrado', (t) async {
    await mount(t);
    await tap(t, 'Notas');
    await tap(t, '#2 ·', contains: true);
    await tap(t, 'Borrar nota');
    await mount(t, revision: 'r2');
    await tap(t, 'Borrar');
    expect(find.textContaining('Cambió la revisión'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets(
    'STEP: límites, selección sin cambio de modo, sustitución y vaciado',
    (t) async {
      await mount(t);
      await tap(t, 'Pasos');
      expect(find.text('Vaciar posición 8'), findsNothing);
      await tap(t, 'Compases');
      await tap(t, '128');
      expect(find.textContaining('4 compases efectivos · 56'), findsOneWidget);
      expect(sent, isEmpty);
      await tap(t, 'Aplicar');
      expect(sent.removeLast(), {'op': 'sequence', 'bars': 128});
      await mount(t, mode: 'STEP', revision: 'r2');
      await tap(t, 'Posición 8 ·', contains: true);
      await enter(t, 'note', '76');
      expect(sent, isEmpty);
      await tap(t, 'Sustituir');
      expect(sent.removeLast(), {
        'op': 'step',
        'step': 1,
        'slot': 8,
        'layer': 3,
        'note': 76,
        'velocity': 90,
        'clear': false,
      });
      await tap(t, 'Vaciar posición 8');
      await tap(t, 'Vaciar');
      expect(sent.single['clear'], isTrue);
      await tap(t, '15\n—');
      expect(find.textContaining('Paso oculto.'), findsOneWidget);
    },
  );

  testWidgets('transponer valida también las posiciones ocultas', (t) async {
    await mount(t, mode: 'STEP');
    await tap(t, 'Transponer capa');
    await enter(t, 'semitones', '1');
    await tap(t, 'Aplicar');
    expect(sent, isEmpty);
    expect(find.textContaining('saldría'), findsOneWidget);
    await enter(t, 'semitones', '-12');
    await tap(t, 'Aplicar');
    expect(sent.single, {'op': 'transpose', 'layer': 3, 'semitones': -12});
  });

  const project = String.fromEnvironment('PATTERN_PROJECT');
  testWidgets('320 puntos, texto al 200 %, navegación sin editar', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final Json? info = project.isEmpty
        ? null
        : jsonDecode(
            Process.runSync('../target/release/g1-core', [
              'editor-info',
              project,
            ]).stdout,
          );
    await mount(t, info: info, scale: 2);
    await tap(t, 'Notas');
    await tap(t, 'Pasos');
    await tap(t, 'Rejilla');
    await tap(t, '1/32');
    expect(find.textContaining('Swing sin efecto'), findsOneWidget);
    await tap(t, 'Aplicar');
    expect(sent.single, {'op': 'sequence', 'grid': 32});
  });
}
