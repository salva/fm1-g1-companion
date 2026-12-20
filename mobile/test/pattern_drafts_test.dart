import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/draft_store.dart';
import 'package:fm1_mobile/mixer.dart';
import 'package:fm1_mobile/pattern_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'mixer_test.dart' as mix show fixture;
import 'pattern_editor_test.dart' as pattern show fixture;

void main() {
  late Directory drafts;
  late List<Map<String, dynamic>> sent;
  setUp(() {
    final root = Directory.systemTemp.createTempSync('fm1-draft-');
    addTearDown(() => root.deleteSync(recursive: true));
    drafts = Directory('${root.path}/revision');
    sent = [];
  });

  Future<void> reopen(
    WidgetTester t, {
    bool mixer = false,
    int section = 2,
    int bpm = 96,
    String revision = 'r1',
  }) async {
    // Drop the whole widget tree without popping or cancelling the open route.
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    void apply(Map<String, dynamic> action, String title) => sent.add(action);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              if (mixer)
                Mixer(
                  info: mix.fixture(),
                  layer: 7,
                  section: section,
                  revision: revision,
                  apply: apply,
                  drafts: drafts,
                )
              else
                PatternEditor(
                  info: pattern.fixture('STEP')..['bpm'] = bpm,
                  layer: 3,
                  revision: revision,
                  apply: apply,
                  drafts: drafts,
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

  Future<void> enter(WidgetTester t, String value, {String? key}) async {
    await t.enterText(
      key == null ? find.byType(TextField) : find.byKey(ValueKey(key)),
      value,
    );
    await t.pumpAndSettle();
  }

  testWidgets('descartar Solo no recrea la propuesta del interruptor', (
    t,
  ) async {
    await reopen(t, mixer: true);
    await tap(t, 'Solo');
    await reopen(t, mixer: true);
    await tap(t, 'Solo');
    await tap(t, 'Descartar');
    expect(DraftStore.hasDrafts(drafts), isFalse);
    expect(find.text('Aplicar'), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('sólo guarda cambios y recupera tras remontar sin publicar', (
    t,
  ) async {
    await reopen(t);
    await tap(t, 'Tempo y swing');
    expect(DraftStore.hasDrafts(drafts), isFalse);
    expect(drafts.existsSync(), isFalse);
    await enter(t, '154', key: 'bpm');
    expect(DraftStore.hasDrafts(drafts), isTrue);
    final file = drafts.listSync().single as File;
    expect(jsonDecode(file.readAsStringSync()), {'bpm': '154'});
    await reopen(t, bpm: 120);
    await tap(t, 'Tempo y swing');
    expect(find.text('Recuperar'), findsNothing);
    await tap(t, 'Cancelar');
    await reopen(t, revision: 'r2');
    await tap(t, 'Tempo y swing');
    expect(find.text('Recuperar'), findsNothing);
    await reopen(t);
    await tap(t, 'Tempo y swing');
    await tap(t, 'Quedarme aquí');
    expect(file.existsSync(), isTrue);
    await tap(t, 'Tempo y swing');
    await tap(t, 'Recuperar');
    expect(sent, isEmpty);
    expect(find.text('154'), findsOneWidget);
    await tap(t, 'Aplicar');
    expect(sent.single, {'op': 'sequence', 'bpm': 154, 'swing': 0});
    expect(DraftStore.hasDrafts(drafts), isFalse);
  });

  testWidgets('separa posiciones STEP y limpia sólo el formulario descartado', (
    t,
  ) async {
    for (final i in [1, 2]) {
      await reopen(t);
      await tap(t, 'Pasos');
      await tap(t, 'Posición $i · Libre');
      await enter(t, '7$i', key: 'note');
    }
    expect(drafts.listSync(), hasLength(2));
    await reopen(t);
    await tap(t, 'Pasos');
    await tap(t, 'Posición 2 · Libre');
    await tap(t, 'Descartar');
    expect(drafts.listSync(), hasLength(1));
    await tap(t, 'Cancelar');
    await tap(t, 'Posición 1 · Libre');
    await tap(t, 'Recuperar');
    expect(find.text('71'), findsOneWidget);
    await tap(t, 'Cancelar');
    await tap(t, 'Descartar');
    expect(DraftStore.hasDrafts(drafts), isFalse);
    expect(sent, isEmpty);
  });

  testWidgets(
    'mezcla: parte, índice y valores incompletos sobreviven al cierre',
    (t) async {
      await reopen(t, mixer: true);
      await tap(t, 'K1');
      await enter(t, '');
      await reopen(t, mixer: true, section: 1);
      await tap(t, 'K1');
      expect(find.text('Recuperar'), findsNothing);
      await tap(t, 'Cancelar');
      await reopen(t, mixer: true);
      await tap(t, 'K2');
      expect(find.text('Recuperar'), findsNothing);
      await tap(t, 'Cancelar');
      await tap(t, 'K1');
      await tap(t, 'Recuperar');
      expect(find.text('Valor no admitido'), findsOneWidget);
      expect(sent, isEmpty);
      await enter(t, '38');
      await tap(t, 'Aplicar');
      expect(sent.single['changes'], [
        {
          'op': 'mix',
          'layer': 7,
          'knobs': [38, 20, 30, 40],
        },
      ]);
      expect(DraftStore.hasDrafts(drafts), isFalse);
    },
  );

  testWidgets('propuesta de interruptor y cancelación aisladas de Ritmo', (
    t,
  ) async {
    await reopen(t);
    await tap(t, 'Tempo y swing');
    await enter(t, '100', key: 'swing');
    await reopen(t, mixer: true);
    await tap(t, 'Solo');
    expect(drafts.listSync(), hasLength(2));
    await reopen(t, mixer: true);
    await tap(t, 'Solo');
    await tap(t, 'Recuperar');
    await tap(t, 'Cancelar');
    expect(drafts.listSync(), hasLength(1));
    await reopen(t);
    await tap(t, 'Tempo y swing');
    await tap(t, 'Recuperar');
    await enter(t, '0', key: 'swing');
    expect(DraftStore.hasDrafts(drafts), isFalse);
    expect(sent, isEmpty);
  });

  testWidgets('datos dañados o demasiado grandes no se recuperan', (t) async {
    await reopen(t);
    await tap(t, 'Tempo y swing');
    await enter(t, '124', key: 'bpm');
    final file = drafts.listSync().single as File;
    for (final source in ['{', '{"unknown":"10"}', '0' * 513]) {
      file.writeAsStringSync(source);
      await reopen(t);
      await tap(t, 'Tempo y swing');
      expect(find.text('Recuperar'), findsNothing);
      expect(find.textContaining('Borrador dañado'), findsOneWidget);
    }
    expect(sent, isEmpty);
  });
}
