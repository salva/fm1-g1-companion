import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/mixer.dart';
import 'package:material_ui/material_ui.dart';

typedef Json = Map<String, dynamic>;

Json fixture() => {
  'modo': 'STEP',
  'pasos_activos': 16,
  'fx_index': 1,
  'palette': [
    {'name': 'COZY 1', 'part': 1},
    {'name': 'LAVA 9', 'part': 90},
  ],
  'capas': [
    for (final id in [2, 7]) {'capa': id, 'efectiva': true},
  ],
  'SONG': {
    'capas_por_parte': [
      [2],
      [2],
    ],
  },
  'music': {
    'layers_enabled': true,
    'mode': 'step',
    'arrangement': {
      'enabled': true,
      'parts': [
        [2],
        [],
      ],
      'known_layers': [2],
    },
    'layers': [
      for (final id in [2, 7])
        {
          'id': id,
          'instrument': 'COZY 1',
          'part': 1,
          'attenuation': 25,
          'mute': true,
          'solo': id == 2,
          'knobs': [10, 20, 30, 40],
          'adsr': [1, 2, 3, 4],
          'lfo': [1, 20, 30, 0],
        },
    ],
    'steps': [
      {'layer': 7, 'step': 15},
      {'layer': 7, 'step': 16},
      {'layer': 0, 'step': 4},
    ],
    'instruments': [
      {
        'fx': [1, 2, 3, 4],
      },
      {
        'fx': [20, 3, 5, 50],
      },
    ],
  },
};

void main() {
  late Json info;
  late List<Json> sent;
  setUp(() {
    sent = [];
    info = fixture();
  });

  Future<void> mount(
    WidgetTester t, {
    int layer = 7,
    String revision = 'r07',
    double scale = 1,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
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
              Mixer(
                info: info,
                layer: layer,
                section: 2,
                revision: revision,
                output: 'Error del sistema',
                apply: (a, _) => sent.add(a),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  void check(Json change) {
    expect(sent.removeAt(0), {
      'op': 'revise',
      'changes': [change],
    });
    expect(sent, isEmpty);
  }

  testWidgets(
    '320dp al 200% · diagnóstico de inclusión implícita, Solo, STEP y salida',
    (t) async {
      await mount(t, scale: 2);
      await tap(t, '¿Por qué no suena?');
      expect(
        find.textContaining('Incluida implícitamente en 02'),
        findsOneWidget,
      );
      expect(find.textContaining('Fuera por Solo de 02'), findsWidgets);
      expect(
        find.textContaining('Notas activas: 1 · Ocultas: 1'),
        findsOneWidget,
      );
      expect(find.textContaining('1 ataque sin máscara'), findsOneWidget);
      expect(find.text('Salida: Error del sistema'), findsOneWidget);
      await tap(t, 'Ir a Mezcla');
      await tap(t, 'Volumen');
      await t.enterText(find.byType(TextField), '101');
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
            .onPressed,
        isNull,
      );
      await t.enterText(find.byType(TextField), '0');
      await tap(t, 'Aplicar');
      check({'op': 'mix', 'layer': 7, 'volume': 0});
    },
  );

  testWidgets(
    'un gesto no publica; proteger borrador al volver o cambiar de revisión',
    (t) async {
      await mount(t);
      await t.dragFrom(
        t.getCenter(find.text('Volumen')) + const Offset(0, 60),
        const Offset(0, 90),
      );
      await t.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('Aplicar'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, 'Seguir editando');
      await mount(t, revision: 'r08');
      expect(find.text('Aplicar'), findsNothing);
      await tap(t, 'Cerrar');
      expect(sent, isEmpty);
    },
  );

  testWidgets('Solo, silencio y paleta se dirigen al ID y conservan mandos', (
    t,
  ) async {
    await mount(t);
    for (final label in ['Solo', 'Silencio']) {
      await tap(t, label);
      await tap(t, 'Aplicar');
      check({
        'op': 'mix',
        'layer': 7,
        (label == 'Solo' ? 'solo' : 'mute'): label == 'Solo',
      });
    }
    await tap(t, 'Instrumento y algoritmo · COZY 1');
    await t.enterText(find.byType(TextField), 'lava');
    await t.pumpAndSettle();
    expect(find.text('COZY 1'), findsNothing);
    await tap(t, 'LAVA 9');
    await tap(t, 'Aplicar');
    check({'op': 'mix', 'layer': 7, 'part': 90});
    expect(info, fixture());
  });

  testWidgets('síntesis y FX · editar sólo un valor por confirmación', (
    t,
  ) async {
    await mount(t, scale: 2);
    for (final (label, field, next, values) in [
      ('K3', 'knobs', '100', [10, 20, 100, 40]),
      ('Sostenimiento', 'adsr', '25', [1, 2, 25, 4]),
      ('Forma', 'lfo', '5 · DRIFT', [5, 20, 30, 0]),
      ('Destino', 'lfo', '6 · PAN', [1, 20, 30, 6]),
      ('División', 'fx', '7 · 1/2', [20, 7, 5, 50]),
    ]) {
      await tap(t, label);
      if (next.contains('·')) {
        await tap(t, next);
      } else {
        await t.enterText(find.byType(TextField), next);
        await t.pumpAndSettle();
      }
      await tap(t, 'Aplicar');
      check(
        field == 'fx'
            ? {'op': 'effects', 'fx': values}
            : {'op': 'mix', 'layer': 7, field: values},
      );
    }
    expect(info, fixture());
  });

  testWidgets('canales desactivados y banco ausente; sin capas', (t) async {
    info['music']['layers_enabled'] = false;
    info['fx_index'] = null;
    await mount(t);
    await tap(t, 'Volumen');
    expect(find.text('Aplicar'), findsNothing);
    expect(find.textContaining('Sin banco activo'), findsOneWidget);
    info['music']['layers'] = [];
    await mount(t, layer: 0);
    expect(find.text('Volumen'), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('LOOP sin SONG usa la única máscara, no las partes guardadas', (
    t,
  ) async {
    final music = info['music'];
    info['modo'] = 'LOOP';
    music['mode'] = 'loop';
    music['events'] = [
      {'layer': 2, 'on': false},
      {'layer': 7, 'on': true},
    ];
    music['arrangement']['enabled'] = false;
    music['layers'][0]['solo'] = false;
    info['SONG']['capas_por_parte'] = [<int>[]];
    await mount(t);
    expect(find.text('Silencio activo'), findsOneWidget);
    await tap(t, '¿Por qué no suena?');
    expect(find.textContaining('Vuelta vacía'), findsOneWidget);
    await tap(t, 'Ir a Mezcla');
    music['layers'][1]['mute'] = false;
    info['SONG']['capas_por_parte'] = [
      [7],
    ];
    await mount(t, revision: 'r08');
    expect(find.text('Pasan la máscara: 1 ataque'), findsOneWidget);
  });

  testWidgets('dos dedos, valor sin cambio y cancelar no editan', (t) async {
    await mount(t);
    final finger = await t.startGesture(t.getCenter(find.text('Solo')));
    await t.tap(find.text('Silencio'));
    await finger.up();
    await t.pumpAndSettle();
    expect(find.text('Aplicar'), findsNothing);
    await tap(t, 'K1');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
          .onPressed,
      isNull,
    );
    await t.tap(find.byTooltip('Sumar uno'));
    await t.pumpAndSettle();
    await tap(t, 'Cancelar');
    expect(sent, isEmpty);
  });

  const demo = String.fromEnvironment('BRUMA');
  if (demo.isNotEmpty) {
    testWidgets('Bruma · editor-info Rust', (t) async {
      final result = Process.runSync('../target/release/g1-core', [
        'editor-info',
        demo,
      ]);
      info = jsonDecode(result.stdout);
      await mount(t, layer: 1, scale: 2);
      await tap(t, 'Instrumento y algoritmo · COZY 1');
      await tap(t, 'LAVA 9');
      await tap(t, 'Aplicar');
      check({'op': 'mix', 'layer': 1, 'part': 90});
    });
  }
}
