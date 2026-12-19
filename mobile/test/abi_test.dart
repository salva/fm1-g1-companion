import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/main.dart';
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
  @override
  Future<List<File>> entries() async => [File('${root.path}/bajo.bin')];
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
