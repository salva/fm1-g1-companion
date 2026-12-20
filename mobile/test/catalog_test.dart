import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/catalog.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/session.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final abi = Abi(
    library: DynamicLibrary.open('../target/release/libfm1_h1.so'),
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
  test('Par explícito: SHA de imagen, JSON ligado, una sola fila e inválidos preservados', () async {
    final bytes = Uint8List(1 << 20);
    final meta = jsonEncode({
      'model': 'FM-1',
      'sha256': sha256.convert(bytes).toString(),
    });
    final a = await lib.importFile(
      'música.BIN',
      Stream.value(bytes),
      metadata: 'otro.json',
      sidecar: text(meta),
      confirm: (result) async => result.report['external'] == true,
    );
    final b = await lib.importFile('otra.bin', Stream.value(bytes));
    final bad = await lib.importFile(
      'mal.bin',
      Stream.value(bytes),
      metadata: 'mal.json',
      sidecar: text('{}'),
    );
    expect(await lib.entries(), hasLength(3));
    expect(lib.take(a).type, 'BIN + JSON');
    expect(lib.take(a).hash, isNot(lib.take(b).hash));
    expect(await lib.sameImage(a, b), isTrue);
    expect((await lib.checkImage(b)).report['checked'], false);
    expect((await lib.checkImage(bad)).error, contains('SHA-256'));
    final json = File(a.path.replaceFirst(RegExp(r'\.bin$'), '.json'));
    expect(json.readAsStringSync(), meta);
    json.writeAsStringSync('$meta ');
    await expectLater(lib.verifyTake(a), throwsA(isA<MissingTake>()));
    await json.delete();
    await expectLater(lib.verifyTake(a), throwsA(isA<MissingTake>()));
    await lib.importFile(
      'nueva.bin',
      Stream.value(bytes),
      metadata: 'nueva.json',
      sidecar: text(meta),
      relocate: lib.take(a),
    );
    await lib.verifyTake(a);
    expect(json.readAsStringSync(), meta);
  });
  test(
    'Sin parcial visible, límites por flujo y relocalización por huella',
    () async {
      await expectLater(
        lib.importFile(
          'x.bin',
          Stream.fromIterable([
            Uint8List(4 << 20),
            [1],
          ]),
        ),
        throwsA(isA<ImportError>()),
      );
      await expectLater(
        lib.importFile(
          'x.bin',
          text('abc'),
          metadata: 'y.json',
          sidecar: Stream.value(Uint8List(65537)),
        ),
        throwsA(isA<ImportError>()),
      );
      await expectLater(
        lib.importFile('x.json', Stream.error(const FileSystemException())),
        throwsA(isA<FileSystemException>()),
      );
      expect(root.listSync(), isEmpty);
      final f = await lib.importFile('../a.json', text('original'));
      expect((await lib.entries()).single.path, f.path);
      expect(lib.take(f).imported, isNotNull);
      await f.parent.delete(recursive: true);
      expect(await lib.entries(), isEmpty);
      expect(lib.missing.single.path, f.path);
      await expectLater(
        lib.importFile('otro.json', text('alterado'), relocate: lib.take(f)),
        throwsA(isA<MissingTake>()),
      );
      expect(f.existsSync(), false);
      await lib.importFile(
        'otro.json',
        text('original'),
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
    final f = old('bajo.bin');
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
    await tester.ensureVisible(find.text('bajo.bin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bajo.bin'));
    expect(opened.map((e) => e?.path), [null, f.path]);
  });

  testWidgets('Pantalla estrecha: búsqueda, retirar y deshacer sin borrar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = old('bajo.bin');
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
    expect(find.text('bajo.bin'), findsOneWidget);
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
