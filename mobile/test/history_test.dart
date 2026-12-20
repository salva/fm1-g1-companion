import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/history.dart';
import 'package:fm1_mobile/library.dart';
import 'package:material_ui/material_ui.dart';

class _UnusedAbi extends Fake implements Abi {}

Uint8List project(int tempo) => utf8.encode('{"tempo":$tempo}');

void main() {
  late Directory root;
  late File take;
  late String hash;
  Future<History> open() => History.open(root, take, hash, project(90));
  setUp(() {
    root = Directory.systemTemp.createTempSync('fm1-history-');
    final dir = Directory('${root.path}/take-a')..createSync();
    take = File('${dir.path}/data.bin')..writeAsStringSync('capture');
    hash = sha256.convert(take.readAsBytesSync()).toString();
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('ramas, rehacer preferido y dos importaciones idénticas', () async {
    final h = await open();
    expect(h.index, 0);
    expect(h.recoveryWarning, isNull);
    expect(h.canUndo || h.canRedo, isFalse);
    final initial = h.file;
    await h.commit(project(91), 'Uno');
    final first = h.file;
    await h.undo();
    await h.commit(project(92), 'Dos');
    expect(h.index, 2);
    expect(h.canRedo, isFalse);
    await h.undo();
    final restored = await open();
    expect(restored.recoveryWarning, isNull);
    expect(restored.file.path, initial.path);
    expect(restored.generation, 4);
    await restored.redo();
    expect(restored.label, 'Dos');
    expect(restored.file.readAsBytesSync(), project(92));
    expect(first.readAsBytesSync(), project(91));
    expect(take.readAsStringSync(), 'capture');
    expect(take.parent.listSync(), hasLength(1));
    final other = Directory('${root.path}/take-b')..createSync();
    take = take.copySync('${other.path}/data.bin');
    expect((await open()).canRedo, isFalse);
  });

  test('sólo una vista puede publicar desde la misma generación', () async {
    final views = await Future.wait([open(), open()]);
    final results = await Future.wait([
      for (final (i, h) in views.indexed)
        h
            .commit(project(100 + i), 'Cambio $i')
            .then(
              (_) => true,
              onError: (Object e) {
                expect(e, isA<StateError>());
                return false;
              },
            ),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
    final stale = views[results.indexOf(false)];
    expect(stale.generation, 0);
    final winner = await open();
    expect(winner.label, 'Cambio ${results.indexOf(true)}');
    await winner.undo();
    await expectLater(stale.commit(project(10), 'Obsoleto'), throwsStateError);
  });

  test('rechaza proyecto inválido, toma sustituida y base alterada', () async {
    final h = await open();
    await expectLater(
      h.commit(utf8.encode('{'), 'Roto'),
      throwsFormatException,
    );
    await expectLater(
      History.open(root, take, hash, project(12)),
      throwsFormatException,
    );
    take.writeAsStringSync('other');
    await expectLater(h.commit(project(92), 'Dos'), throwsFormatException);
    await expectLater(open(), throwsFormatException);
    take.writeAsStringSync('capture');
    h.file.writeAsBytesSync(project(95));
    await expectLater(h.commit(project(94), 'Tres'), throwsFormatException);
    await expectLater(open(), throwsFormatException);
    expect(h.generation, 0);
  });

  test(
    'BIN + JSON: valida la huella de Library al abrir y al escribir',
    () async {
      final lib = Library(root, _UnusedAbi());
      final metadata = File('${take.parent.path}/data.json');
      metadata.writeAsStringSync('{"version":1}');
      await expectLater(open(), throwsFormatException); // BIN-only digest
      hash = await lib.fingerprint(take);
      final h = await open();
      await h.commit(project(91), 'Uno');
      final restored = await open();
      expect(restored.label, 'Uno');
      metadata.writeAsStringSync('{"version":2}');
      await expectLater(restored.undo(), throwsFormatException);
      await expectLater(open(), throwsFormatException);
      metadata.deleteSync();
      await expectLater(
        restored.commit(project(92), 'Dos'),
        throwsFormatException,
      );
      await expectLater(open(), throwsFormatException);
      expect(restored.generation, 1);
      metadata.writeAsStringSync('{"version":1}');
      await restored.undo();
      expect((await open()).index, 0);
    },
  );

  test('no acepta metadatos enlazados ni mayores de 64 KiB', () async {
    final metadata = File('${take.parent.path}/data.json');
    final target = File('${root.path}/other.json')..writeAsStringSync('{}');
    metadata.writeAsStringSync('{}');
    hash = await Library(root, _UnusedAbi()).fingerprint(take);
    metadata.deleteSync();
    final link = Link(metadata.path)..createSync(target.path);
    await expectLater(open(), throwsFormatException);
    link.deleteSync();
    metadata.writeAsBytesSync(Uint8List(65537));
    final second = sha256.convert(metadata.readAsBytesSync());
    final first = sha256.convert(take.readAsBytesSync());
    hash = sha256.convert(utf8.encode('BIN+JSON:$first:$second')).toString();
    await expectLater(open(), throwsFormatException);
  });

  test('no sigue enlaces al exterior', () async {
    final outside = Directory('${root.path}/outside')..createSync();
    Link('${root.path}/sessions').createSync(outside.path);
    await expectLater(open(), throwsFormatException);
    expect(outside.listSync(), isEmpty);
  });

  test('un nodo dañado invalida su generación, no la anterior', () async {
    final h = await open();
    await h.commit(project(91), 'Uno');
    await h.commit(project(92), 'Dos');
    h.file.writeAsStringSync('{}');
    final recovered = await open();
    expect(recovered.label, 'Uno');
    expect(recovered.recoveryWarning, contains('r2'));
    expect(recovered.canRedo, isFalse);
    await recovered.commit(project(93), 'Tres');
    expect((await open()).label, 'Tres');
  });

  test('una rama dañada no oculta la rama activa ni su padre', () async {
    final h = await open();
    await h.commit(project(91), 'A');
    final damaged = h.file;
    await h.undo();
    await h.commit(project(92), 'B');
    await h.commit(project(93), 'C');
    damaged.deleteSync();
    final recovered = await open();
    expect(recovered.label, 'C');
    await recovered.undo();
    expect(recovered.label, 'B');
    expect((await open()).label, 'B');
  });

  test('manifiesto truncado o ausente no elige por fecha', () async {
    final h = await open();
    await h.commit(project(91), 'Uno');
    await h.commit(project(92), 'Dos');
    final path = h.file.parent.parent.path;
    File('$path/manifest-0.json').writeAsStringSync('{');
    final previous = await open();
    expect(previous.label, 'Uno');
    expect(previous.recoveryWarning, contains('r2'));
    File('$path/manifest-1.json').deleteSync();
    final restored = await open();
    expect(restored.index, 0);
    expect(restored.recoveryWarning, contains('r1'));
    expect(restored.canRedo, isFalse);
  });

  testWidgets(
    'nombres persistentes, salto de rama y recuperación tras fallo de publicación',
    (tester) async {
      late History h;
      await tester.runAsync(() async {
        h = await open();
        await h.commit(project(91), 'Uno');
        await h.undo();
        await h.commit(project(92), 'Dos');
        final blocker = Directory('${h.file.parent.parent.path}/.save-0')
          ..createSync();
        await expectLater(
          h.commit(project(93), 'Tres'),
          throwsA(isA<FileSystemException>()),
        );
        expect(h.generation, 3);
        expect(h.label, 'Dos');
        blocker.deleteSync();
        h = await open();
        expect(h.label, 'Dos');
      });
      bool? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  changed = await h.show(context);
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> publish(Finder finder) async {
        final old = h.generation;
        await tester.tap(finder);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        for (var i = 0; i < 100 && old == h.generation; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(h.generation, old + 1);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Abrir'));
      expect(find.text('Sin confirmar'), findsOneWidget);
      await tap(find.byTooltip('Nombrar r2'));
      await tester.enterText(find.byType(TextFormField), 'Bruma');
      await publish(find.text('Guardar'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(changed, isFalse);
      await tester.runAsync(() async {
        h = await open();
      });
      await tap(find.text('Abrir'));
      await publish(find.text('r2 · Bruma'));
      expect(changed, isTrue);
      expect(h.file.readAsBytesSync(), project(91));
      await tap(find.text('Abrir'));
      await publish(find.textContaining('· Tres'));
      await tester.runAsync(() async {
        final restored = await open();
        expect(restored.label, 'Tres');
        await restored.undo();
        expect(restored.label, 'Dos');
      });
    },
  );
}
