import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/main.dart';
import 'package:fm1_mobile/session.dart';
import 'package:material_ui/material_ui.dart';

// H1: one 96-tick pass, C4 played for half of it.
Uint8List image() {
  final b = Uint8List(1 << 20)..fillRange(0, 1 << 20, 255);
  void word(int at, int n) =>
      ByteData.sublistView(b).setUint32(at, n, Endian.little);
  int crc(int at, int length) {
    var sum = 0xffffffff;
    for (final x in b.getRange(at, at + length)) {
      sum ^= x;
      for (var i = 0; i < 8; i++) {
        sum = (sum >> 1) ^ ((sum & 1) == 1 ? 0xedb88320 : 0);
      }
    }
    return sum ^ 0xffffffff;
  }

  const state = 0xfc000, ring = 0xc8000, body = ring + 256, len = 28 + 2352;
  b.fillRange(state, state + 4096, 0);
  b.setAll(state, 'X0X0'.codeUnits);
  word(state + 8, 1);
  word(state + 12, 3344);
  b.setAll(state + 256, 'H1H1\x09'.codeUnits);
  b[state + 268] = 120;
  word(state + 16, crc(state + 256, 3344));
  word(state + 28, crc(state, 28));
  b.setAll(ring, 'H1LR'.codeUnits);
  word(ring + 4, 1);
  word(ring + 8, len);
  b.fillRange(body, body + len, 0);
  b.setAll(body, 'H1LP'.codeUnits);
  b.setAll(body + 4, [
    2,
    0,
    2,
    0,
    96,
    0,
    0,
    0,
    0,
    0,
    60,
    1,
    1,
    1,
    99,
    0,
    48,
    0,
    60,
    0,
    1,
    1,
    0,
    0,
  ]);
  b.setAll(body + 28, 'H1SG'.codeUnits);
  b[body + 28 + 10] = 1;
  b[body + 28 + 2060] = 1;
  word(ring + 12, crc(body, len));
  return b;
}

class TestLibrary extends Library {
  TestLibrary(super.root, super.abi);
  final selection = Completer<File?>();
  @override
  Future<File?> pick() => selection.future;
  @override
  Future<List<File>> entries() async => [File('${root.path}/bajo.bin')];
  @override
  Future<String> fingerprint(File file) async =>
      sha256.convert(file.readAsBytesSync()).toString();
}

// Hold a real native result across a lifecycle transition.
class DelayedAbi extends Abi {
  DelayedAbi()
    : super(library: DynamicLibrary.open('../target/release/libfm1_h1.so'));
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
    library: DynamicLibrary.open('../target/release/libfm1_h1.so'),
  );
  test('100 ciclos BIN → JSON → MIDI con la biblioteca real', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final bin = await File('${dir.path}/prueba.bin').writeAsBytes(image());
    final a = await abi.load(bin.path);
    expect(a.info['origin'], 'image_unchecked');
    expect(a.info['attacks'], 1);
    expect(a.info['song']['duracion_segundos'], 0.5);
    expect(a.midi.take(4), 'MThd'.codeUnits);
    const output = String.fromEnvironment('FM1_SYNTHETIC');
    if (output.isNotEmpty) {
      expect(FileSystemEntity.typeSync(output), FileSystemEntityType.notFound);
      await Directory(output).create();
      await bin.copy('$output/prueba.bin');
      await File('$output/proyecto.json').writeAsBytes(a.project);
      await File('$output/cancion.mid').writeAsBytes(a.midi);
    }
    final project = await File('${dir.path}/canción.json')
        .writeAsBytes(a.project);
    for (var i = 0; i < 100; i++) {
      final b = await abi.load(i.isEven ? project.path : bin.path);
      expect(b.midi, a.midi);
      expect(b.info['song'], a.info['song']);
      expect(b.project, a.project);
    }
    await project.writeAsString('{}');
    await expectLater(abi.load(project.path), throwsA(isA<AbiError>()));
    expect((await abi.load(bin.path)).midi, a.midi);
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
      // Older song/1 files inherit the H1SG bar exponent (byte 5).
      final record = old['h1']['record'] as List;
      old['music']['bars'] ??= 1 << (record[record.length - 2352 + 5] as int);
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
      final source = await File('${take.path}/bajo.bin').writeAsBytes(image());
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
          'take': '../fuera.bin',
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
      final file = File('${dir.path}/bajo.bin')..writeAsBytesSync(image());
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
      file.writeAsBytesSync(image()..[0] = 42);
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
      expect(preview, isNot(contains('bajo.bin')));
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
    final file = File('${dir.path}/bajo.bin')..writeAsBytesSync(image());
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
    final file = File('${dir.path}/bajo.bin')..writeAsBytesSync(image());
    final delayed = DelayedAbi();
    await tester.pumpWidget(Companion(TestLibrary(dir, delayed)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bajo.bin'));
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
    await tester.tap(find.text('bajo.bin'));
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
    File('${dir.path}/bajo.bin').writeAsBytesSync(image());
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
    await tester.tap(find.text('bajo.bin'));
    await tester.pumpAndSettle();
    expect(find.text('Imagen sin referencia'), findsOneWidget);
    expect(find.textContaining('120 BPM'), findsOneWidget);
    expect(find.text('Exportar MIDI'), findsOneWidget);
    expect(find.text('Exportar JSON'), findsOneWidget);
  });
}
