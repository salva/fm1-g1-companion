// FM1_BRUMA=/.../Bruma.json flutter test test/window_test.dart
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/main.dart';
import 'package:fm1_mobile/mixer.dart';
import 'package:fm1_mobile/pattern_editor.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final bruma =
      Platform.environment['FM1_BRUMA'] ??
      const String.fromEnvironment('FM1_BRUMA');
  for (final (width, height, scale) in [
    (320, 640, 2),
    (360, 720, 1),
    (640, 320, 1),
  ]) {
    testWidgets(
      'Bruma · ventana $width×$height al ${scale * 100}% · misma toma e historial',
      (t) async {
        final root = Directory.systemTemp.createTempSync('fm1-window-');
        addTearDown(() => root.deleteSync(recursive: true));
        final folder = Directory('${root.path}/take-demo')..createSync();
        File(bruma).copySync('${folder.path}/Bruma.json');
        final library = Library(
          root,
          Abi(library: DynamicLibrary.open('../target/release/libg1_core.so')),
        );
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width.toDouble(), height.toDouble());
        t.platformDispatcher.textScaleFactorTestValue = scale.toDouble();
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);

        // Yield to filesystem callbacks as well as advancing the ABI poll timer.
        Future<void> idle() async {
          await t.pump();
          for (
            var i = 0;
            i < 500 &&
                find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
            i++
          ) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await t.pump(const Duration(milliseconds: 20));
          }
          expect(find.byType(LinearProgressIndicator), findsNothing);
          await t.pumpAndSettle();
        }

        Future<void> reveal(Finder f, {bool up = false}) async {
          if (f.hitTestable().evaluate().length == 1) return;
          if (f.evaluate().isEmpty) {
            await t.scrollUntilVisible(
              f,
              up ? -120 : 120,
              scrollable: find.byType(Scrollable).first,
            );
          } else {
            await Scrollable.ensureVisible(t.element(f), alignment: .5);
          }
          await t.pumpAndSettle();
          expect(f.hitTestable(), findsOneWidget);
        }

        Future<void> tap(String label, {bool up = false}) async {
          final f = find.text(label);
          await reveal(f, up: up);
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await t.pumpWidget(Companion(library));
        await idle();
        await reveal(find.text('Bruma.json'));
        await t.tap(find.text('Bruma.json'));
        await idle();
        expect(find.text('Toma demo · r1'), findsOneWidget);
        expect(find.textContaining('8 partes'), findsOneWidget);
        await tap('Origen y patrón');
        await reveal(find.byType(SelectableText));
        expect(
          t.widget<SelectableText>(find.byType(SelectableText)).data,
          contains('Huella privada'),
        );
        await tap('Editar', up: true);
        if (width == 360) {
          await reveal(find.text('01').first);
          await t.drag(find.text('01').first, const Offset(-210, 0));
          await t.pumpAndSettle();
          await t.tap(find.text('08').hitTestable());
          await t.pumpAndSettle();
          expect(find.text('Parte 8 de 8'), findsOneWidget);
        }
        if (width != 320) await tap('Lista', up: true);
        await tap('Parte 5');
        expect(find.text('02 URCHIN 3 · 03 KOI 3 · 05 TIDE 1'), findsOneWidget);
        await reveal(find.text('Parte 5 de 8'));
        expect(find.textContaining('01 COZY 1 · Excluida'), findsOneWidget);
        await tap('TIDE 1');
        await tap('Patrón', up: true);
        await reveal(find.text('Tempo y swing'));
        final pattern = t.widget<PatternEditor>(find.byType(PatternEditor));
        expect(pattern.layer, 5);
        expect(pattern.revision, 'Toma demo · r1');
        await tap('Tempo y swing');
        final bpm = find.byKey(const ValueKey('bpm'));
        await t.enterText(bpm, '146');
        t.view.viewInsets = FakeViewPadding(bottom: height * .38);
        await t.pumpAndSettle();
        await reveal(bpm);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        await reveal(find.text('Aplicar'));
        await t.tap(find.text('Aplicar'));
        await idle();
        await tap('Mezcla', up: true);
        await reveal(find.textContaining('Toma demo · r2'));
        final mixer = t.widget<Mixer>(find.byType(Mixer));
        expect(mixer.layer, 5);
        expect(mixer.section, 5);
        expect(mixer.revision, 'Toma demo · r2');
        expect(mixer.info['bpm'], 146);
        final volume = find.text('Volumen');
        await t.ensureVisible(volume);
        await t.pumpAndSettle();
        await t.dragFrom(
          t.getCenter(volume) + const Offset(0, 60),
          const Offset(0, 90),
        );
        await t.pumpAndSettle();
        expect(find.text('Aplicar'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await tap('Descartar');
        await t.tap(find.byTooltip('Historial'));
        await t.pumpAndSettle();
        expect(find.textContaining('Actual · Desde'), findsOneWidget);
        expect(find.byType(ListTile), findsNWidgets(2));
        await t.tap(find.textContaining('Original'));
        await idle();
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await reveal(find.text('Toma demo · r1'), up: true);
        expect(find.text('Toma demo · r1'), findsOneWidget);
        expect(find.text('96 BPM'), findsOneWidget);
      },
      skip: bruma.isEmpty,
    );
  }
}
