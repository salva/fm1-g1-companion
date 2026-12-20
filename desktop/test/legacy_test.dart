import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/legacy.dart';

// Dos ataques de la misma nota en el mismo tick y sin cierre explícito.
// CRC precalculados con zlib, MIDI de referencia generado por fm1.music.
Uint8List sample(
  int version,
  int part,
  int crc, {
  Map<int, int> changes = const {},
}) {
  final event = [0, 0, 60, 1, part, 0];
  final blob = [
    ...'H1LP'.codeUnits,
    version,
    0,
    2,
    0,
    255,
    255,
    0,
    0,
    ...event,
    0,
    0,
    ...event,
    65,
    0,
  ];
  changes.forEach((i, value) => blob[i] = value);
  List<int> pack(List<int> data) {
    final result = <int>[];
    for (var i = 0; i < data.length; i += 7) {
      final mask = result.length;
      result.add(0);
      for (var j = 0; j < 7 && i + j < data.length; j++) {
        result[mask] |= (data[i + j] >> 7) << j;
        result.add(data[i + j] & 127);
      }
    }
    return result;
  }

  const prefix = [0xf0, 0x7d, 0x68, 0x31];
  final meta = Uint8List(58)
    ..setAll(0, [1, 100, 4])
    ..[54] = blob.length;
  return Uint8List.fromList([
    ...prefix,
    0x48,
    ...pack(meta),
    0xf7,
    ...prefix,
    0x44,
    0,
    0,
    ...pack(blob),
    0xf7,
    ...prefix,
    0x45,
    ...pack(
      (ByteData(4)..setUint32(0, crc, Endian.little)).buffer.asUint8List(),
    ),
    0xf7,
  ]);
}

void main() {
  final raw = File('../tests/fixtures/export.syx').readAsBytesSync();
  test('simulador H1: mismas pistas y MIDI exacto que fm1.music', () {
    final loop = decodeLegacy(raw);
    expect((loop.bpm, loop.meter, loop.ticks), (112, (4, 4), 768));
    expect(loop.tracks.keys, [
      'Capa 1 - COZY 1',
      'Capa 2 - KOI 1',
      'Capa 3 - PIP 1',
    ]);
    expect(
      loop.tracks.values.map((events) => events.where((e) => e.on).length),
      [2, 1, 48],
    );
    expect(
      sha256.convert(loop.midi()).toString(),
      '81bab827b220ec43995e2a1a74227a9d1bc252ffb760bbe63d629f749201d02d',
    );
  });

  test('tramas incompletas, canceladas, fuera de secuencia o dañadas', () {
    final first = raw.indexOf(0xf0, 1);
    final second = raw.indexOf(0xf0, first + 1);
    for (final damaged in [
      Uint8List.fromList(raw)..[first + 24] ^= 1,
      Uint8List.fromList(raw)..[first + 7] = 128,
      Uint8List.fromList(raw)..[raw.length - 6] |= 16,
      Uint8List.fromList(raw)..[raw.length - 2] ^= 1,
      Uint8List.fromList(raw)..[67] ^= 1,
      raw.sublist(0, raw.length - 1),
      Uint8List.fromList([...raw.take(first), ...raw.skip(second)]),
      Uint8List.fromList([...raw, ...raw]),
      Uint8List.fromList([0xf0, 0x7d, 0x68, 0x31, 0x58, 0xf7]),
    ]) {
      expect(() => decodeLegacy(damaged), throwsFormatException);
    }
  });

  test('metadatos fuera del CRC, pero BPM y compás deben ser válidos', () {
    expect(decodeLegacy(Uint8List.fromList(raw)..[7] = 120).bpm, 120);
    expect(
      () => decodeLegacy(Uint8List.fromList(raw)..[7] = 0),
      throwsFormatException,
    );
    expect(
      () => decodeLegacy(Uint8List.fromList(raw)..[8] = 5),
      throwsFormatException,
    );
  });

  test('H1LP v1/v2, parte sin capa, reataque y cierre a 65535 ticks', () {
    final loop = decodeLegacy(sample(1, 128, 0x94e433f6));
    expect(loop.tracks.keys.single, 'COZY 1');
    expect(loop.tracks.values.single.first.velocity, 127);
    expect(
      sha256.convert(loop.midi()).toString(),
      '5b84599284a899023a92b3375e96416c8ad9da862a7a350e0cede68f88feb554',
    );
    expect(
      decodeLegacy(sample(2, 66, 0xac21fadc)).tracks.keys.single,
      'URCHIN 3',
    );
    expect(
      decodeLegacy(sample(2, 90, 0x33981eae)).tracks.keys.single,
      'LAVA 9',
    );
    expect(decodeLegacy(sample(2, 9, 0xa1c5361e)).tracks.keys.single, 'H1 (9)');
  });

  test('CRC válido no basta si el contenido H1LP es incorrecto', () {
    for (final (offset, value, crc) in [
      (14, 128, 0x81df81cd),
      (17, 17, 0xecf7a0bd),
      (18, 128, 0x658ab2b7),
      (4, 3, 0x02aade91),
      (6, 3, 0x94a7df76),
    ]) {
      expect(
        () => decodeLegacy(sample(2, 240, crc, changes: {offset: value})),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'detalle',
            anyOf(contains('H1LP'), contains('bucle')),
          ),
        ),
      );
    }
  });
}
