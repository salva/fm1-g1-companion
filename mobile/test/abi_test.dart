import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/main.dart';
import 'package:fm1_mobile/session.dart';
import 'package:material_ui/material_ui.dart';

import '../test_driver/capture.dart';

class TestLibrary extends Library {
  TestLibrary(super.root, super.abi);
  final selection = Completer<File?>();
  @override
  Future<File?> pick() => selection.future;
  @override
  Future<List<File>> entries() async => [File('${root.path}/bajo.zip')];
  @override
  Future<String> fingerprint(File file) async =>
      sha256.convert(file.readAsBytesSync()).toString();
}

// Hold a real native result across a lifecycle transition.
class DelayedAbi extends Abi {
  DelayedAbi()
    : super(library: DynamicLibrary.open('../target/release/libg1_core.so'));
  final release = Completer<void>();
  bool ready = false;
  @override
  Future<Song> load(String path) async {
    final song = await super.load(path);
    ready = true;
    await release.future;
    return song;
  }
}

void suspend(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void resume(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  final abi = Abi(
    library: DynamicLibrary.open('../target/release/libg1_core.so'),
  );
  test('100 ciclos ZIP → JSON → MIDI con la biblioteca real', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final zip = await File('${dir.path}/prueba.zip').writeAsBytes(capture());
    final a = await abi.load(zip.path);
    expect(a.info['origin'], 'image_checked');
    expect(a.info['attacks'], 1);
    expect(a.info['song']['duracion_segundos'], 0.5);
    expect(a.midi.take(4), 'MThd'.codeUnits);
    const output = String.fromEnvironment('FM1_SYNTHETIC');
    if (output.isNotEmpty) {
      expect(FileSystemEntity.typeSync(output), FileSystemEntityType.notFound);
      await Directory(output).create();
      await zip.copy('$output/prueba.zip');
      await File('$output/proyecto.json').writeAsBytes(a.project);
      await File('$output/cancion.mid').writeAsBytes(a.midi);
    }
    final project = await File('${dir.path}/canción.json')
        .writeAsBytes(a.project);
    for (var i = 0; i < 100; i++) {
      final b = await abi.load(i.isEven ? project.path : zip.path);
      expect(b.midi, a.midi);
      expect(b.info['song'], a.info['song']);
      expect(b.project, a.project);
    }
    await project.writeAsString('{}');
    await expectLater(abi.load(project.path), throwsA(isA<AbiError>()));
    expect((await abi.load(zip.path)).midi, a.midi);
  });

  const reference = String.fromEnvironment('FM1_REFERENCE');
  if (reference.isNotEmpty) {
    test('ZIP y revisión de referencia coinciden con la CLI', () async {
      final project = await abi.load('$reference/cancion.json');
      final zip = await abi.load('$reference/first.zip');
      final cli = await File('$reference/proyecto.mid').readAsBytes();
      expect(listEquals(project.midi, cli), isTrue);
      expect(listEquals(zip.midi, project.midi), isTrue);
      expect(
        equals(project.info['song']).matches(zip.info['song'], {}),
        isTrue,
      );
      final old = jsonDecode(utf8.decode(project.project));
      final fresh = jsonDecode(utf8.decode(zip.project));
      expect(equals(old['music']).matches(fresh['music'], {}), isTrue);
    });
  }

  test(
    'Reinicio: sólo una toma enumerada y completa puede recuperarse',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final lib = Library(dir, abi);
      final take = await dir.createTemp('take-');
      final source = await File('${take.path}/bajo.zip')
          .writeAsBytes(capture());
      await File('${take.path}/data.partial').writeAsString('incompleta');
      final digest = await lib.fingerprint(source);
      final checkpoint = Session(dir)
        ..save(Stage.idle, selected: source, hash: digest);
      checkpoint.save(Stage.midi);
      await File('${dir.path}/session-v1.json.partial').writeAsString('{');
      final entries = await lib.entries();
      expect(entries.single.path, source.path);
      final restored = Session(dir);
      expect(restored.restore(entries)?.path, source.path);
      expect(restored.stage, Stage.midi);
      expect(restored.digest, digest);
      await source.delete();
      final empty = await lib.entries();
      expect(() => Session(dir).restore(empty), throwsA(isA<MissingTake>()));
      final record = File('${dir.path}/session-v1.json');
      await record.writeAsString(
        jsonEncode({
          'v': 1,
          'stage': 'idle',
          'take': '../fuera.zip',
          'sha256': digest,
        }),
      );
      expect(() => Session(dir).restore(entries), throwsA(isA<MissingTake>()));
      await record.writeAsString('{');
      expect(() => Session(dir).restore(entries), throwsFormatException);
    },
  );

  testWidgets(
    'Restaura, no repite entregas y bloquea copias cambiadas tras suspensión',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/bajo.zip')..writeAsBytesSync(capture());
      final lib = TestLibrary(dir, abi);
      Session(
        dir,
      ).save(Stage.project, selected: file, hash: await lib.fingerprint(file));
      await tester.pumpWidget(Companion(lib));
      await tester.pumpAndSettle();
      expect(find.textContaining('Destino incierto'), findsOneWidget);
      expect(find.textContaining('120 BPM'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      final session = Session(dir)..restore([file]);
      expect(session.stage, Stage.idle);
      suspend(tester);
      resume(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('reabierta y validada'), findsOneWidget);
      expect(find.textContaining('120 BPM'), findsOneWidget);
      suspend(tester);
      file.writeAsBytesSync(capture()..[0] = 42);
      resume(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('falta o cambió'), findsOneWidget);
      expect(find.text('Exportar MIDI'), findsNothing);
      await tester.tap(find.byTooltip('Ayuda y avisos'));
      await tester.pumpAndSettle();
      final preview = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .first
          .data!;
      expect(preview, contains('ABI 1'));
      expect(preview, isNot(contains('bajo.zip')));
      expect(preview, isNot(contains(dir.path)));
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.text('Copiar diagnóstico'));
      await tester.pumpAndSettle();
      expect(copied, preview);
    },
  );

  testWidgets('El selector devuelve la copia antes de reanudar Android', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/bajo.zip')..writeAsBytesSync(capture());
    final lib = TestLibrary(dir, abi);
    await tester.pumpWidget(Companion(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar'));
    suspend(tester);
    lib.selection.complete(file);
    await tester.pump();
    expect(Session(dir).restore([file]), isNull);
    resume(tester);
    await tester.pumpAndSettle();
    expect(Session(dir).restore([file])?.path, file.path);
    expect(find.textContaining('120 BPM'), findsOneWidget);
    expect(find.textContaining('interrumpida'), findsNothing);
  });

  testWidgets('Una validación tardía no confirma una sesión tras suspender', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/bajo.zip')..writeAsBytesSync(capture());
    final delayed = DelayedAbi();
    await tester.pumpWidget(Companion(TestLibrary(dir, delayed)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bajo.zip'));
    for (var i = 0; i < 100 && !delayed.ready; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(delayed.ready, isTrue);
    suspend(tester);
    resume(tester);
    delayed.release.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Validación interrumpida'), findsOneWidget);
    expect(Session(dir).restore([file]), isNull);
    await tester.tap(find.text('bajo.zip'));
    await tester.pumpAndSettle();
    expect(Session(dir).restore([file])?.path, file.path);
    expect(find.textContaining('120 BPM'), findsOneWidget);
  });

  testWidgets('360×800, búsqueda y navegación sin dispositivo', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/bajo.zip').writeAsBytesSync(capture());
    await tester.pumpWidget(Companion(TestLibrary(dir, abi)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'bajo');
    await tester.tap(find.text('Dispositivo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('USB no disponible'), findsOneWidget);
    await tester.tap(find.text('Escucha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ir a Biblioteca'));
    await tester.pumpAndSettle();
    expect(find.text('bajo'), findsOneWidget);
    await tester.tap(find.text('bajo.zip'));
    await tester.pumpAndSettle();
    expect(find.text('Captura G1 verificada'), findsOneWidget);
    expect(find.textContaining('120 BPM'), findsOneWidget);
    expect(find.text('Exportar MIDI'), findsOneWidget);
    expect(find.text('Exportar JSON'), findsOneWidget);
  });
}
