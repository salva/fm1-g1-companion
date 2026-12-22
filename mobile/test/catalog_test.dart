import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import '../test_driver/capture.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/catalog.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/session.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final abi = Abi(
    library: DynamicLibrary.open('../target/release/libg1_core.so'),
  );
  late Directory root;
  late Library lib;
  setUp(() {
    root = Directory.systemTemp.createTempSync();
    lib = Library(root, abi);
  });
  tearDown(() => root.deleteSync(recursive: true));
  Stream<List<int>> text(String s) => Stream.value(utf8.encode(s));
  File old(String name) {
    final dir = root.createTempSync('take-');
    return File('${dir.path}/$name')..writeAsStringSync('{"v":1}');
  }

  test('v1: tres ocasiones, referencia previa y cambio A → B → A', () async {
    final a = old('tema.json'), b = old('tema.json'), c = old('tema.json');
    Session(root).save(Stage.idle, selected: a, hash: await lib.fingerprint(a));
    await a.writeAsString('{"v":2}');
    expect(await lib.entries(), hasLength(3));
    expect(lib.take(a).receipt['origin'], 'Referencia de sesión v1');
    expect(lib.take(b).receipt['origin'], 'Primera lectura local');
    expect(lib.take(b).imported, isNull);
    expect(lib.take(b).hash, lib.take(c).hash);
    expect(lib.take(b).id, isNot(lib.take(c).id));
    lib.label(c, title: 'Bruma', collections: {'Ensayo', 'Directo'});
    final at = lib.take(c).receipt['at'];
    Session(root).save(Stage.idle, selected: b, hash: await lib.fingerprint(b));
    await b.writeAsString('{"v":2}');
    lib = Library(root, abi);
    await lib.entries();
    for (final f in [a, b]) {
      await expectLater(lib.verifyTake(f), throwsA(isA<MissingTake>()));
      expect(lib.take(f).status, 'Conflicto');
    }
    await lib.verifyTake(c);
    expect(lib.take(c).title, 'Bruma');
    expect(lib.take(c).collections, {'Ensayo', 'Directo'});
    expect(lib.take(c).receipt['at'], at);
    File('${root.path}/receipt-${lib.take(a).id}.json').writeAsStringSync('{');
    expect(await lib.entries(), hasLength(3));
    expect(lib.take(a).status, 'Registro ilegible');
    await lib.verifyTake(c);
  });
  test('Sólo admite ZIP G1 verificado; compara la memoria', () async {
    for (final name in ['x.bin', 'x.zip', 'x.json']) {
      await expectLater(
        lib.importFile(name, text('{}')),
        throwsA(isA<AbiError>()),
      );
    }
    for (final map in [1, 5]) {
      await expectLater(
        lib.importFile('x.zip', Stream.value(capture(map: map))),
        throwsA(isA<AbiError>()),
      );
    }
    expect(await lib.entries(), isEmpty);
    final a = await lib.importFile('toma.ZIP', Stream.value(capture()));
    final b = await lib.importFile('otra.zip', Stream.value(capture()));
    final c = await lib.importFile(
      'rápida.zip',
      Stream.value(capture(bpm: 160)),
    );
    expect(await lib.entries(), hasLength(3));
    expect(await lib.sameImage(a, b), isTrue);
    expect(await lib.sameImage(a, c), isFalse);
  });
  test(
    'Sin parcial visible, límites por flujo y relocalización por huella',
    () async {
      await expectLater(
        lib.importFile(
          'x.zip',
          Stream.fromIterable([
            Uint8List(4 << 20),
            [1],
          ]),
        ),
        throwsA(isA<ImportError>()),
      );
      await expectLater(
        lib.importFile('x.json', Stream.error(const FileSystemException())),
        throwsA(isA<FileSystemException>()),
      );
      expect(root.listSync(), isEmpty);
      final original = capture();
      final f = await lib.importFile('../a.zip', Stream.value(original));
      expect((await lib.entries()).single.path, f.path);
      expect(lib.take(f).imported, isNotNull);
      await f.parent.delete(recursive: true);
      expect(await lib.entries(), isEmpty);
      expect(lib.missing.single.path, f.path);
      await expectLater(
        lib.importFile(
          'otro.zip',
          Stream.value(capture(bpm: 160)),
          relocate: lib.take(f),
        ),
        throwsA(isA<MissingTake>()),
      );
      expect(f.existsSync(), false);
      await lib.importFile(
        'otro.zip',
        Stream.value(original),
        relocate: lib.take(f),
      );
      await lib.verifyTake(f);
    },
  );
  test('Una referencia perdida no legitima una nueva lectura', () async {
    final f = old('toma.json');
    await lib.entries();
    File('${root.path}/receipt-${lib.take(f).id}.json').deleteSync();
    f.writeAsStringSync('{"v":3}');
    lib = Library(root, abi);
    await lib.entries();
    expect(lib.take(f).status, 'Registro ilegible');
    await expectLater(lib.verifyTake(f), throwsA(isA<MissingTake>()));
  });

  testWidgets('Texto grande y retorno desde ficha conservan la consulta', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = old('bajo.zip');
    final files = (await tester.runAsync(() => lib.entries()))!;
    final bucket = PageStorageBucket();
    final opened = <File?>[];
    final panel = MaterialApp(
      home: Scaffold(
        body: PageStorage(
          bucket: bucket,
          child: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: CatalogView(
              library: lib,
              files: files,
              current: null,
              busy: false,
              open: opened.add,
              refresh: () async {},
              backup: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(panel);
    await tester.tap(find.text('Importar'));
    await tester.enterText(find.byType(TextFormField), 'bajo');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(panel);
    expect(find.text('bajo'), findsOneWidget);
    await tester.ensureVisible(find.text('bajo.zip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bajo.zip'));
    expect(opened.map((e) => e?.path), [null, f.path]);
  });

  testWidgets('Pantalla estrecha: búsqueda, retirar y deshacer sin borrar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = old('bajo.zip');
    final files = (await tester.runAsync(() => lib.entries()))!;
    lib.label(f, collections: {'Ensayo'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogView(
            library: lib,
            files: files,
            current: null,
            busy: false,
            open: (_) {},
            refresh: () async {},
            backup: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Importar'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'nada');
    await tester.pumpAndSettle();
    expect(find.text('Sin coincidencias'), findsOneWidget);
    await tester.tap(find.byTooltip('Limpiar búsqueda'));
    await tester.pumpAndSettle();
    expect(find.text('bajo.zip'), findsOneWidget);
    await tester.tap(find.byTooltip('Opciones de ${lib.take(f).shortId}'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quitar de Ensayo'));
    await tester.pumpAndSettle();
    expect(lib.take(f).collections, isEmpty);
    expect(f.existsSync(), isTrue);
    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    expect(lib.take(f).collections, {'Ensayo'});
  });
}
