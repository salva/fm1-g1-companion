import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

// Synthetic G1W1 on GFP1: one 96-tick pass, C4 played for half of it.
// The inner state, loop and SONG tags are part of G1's persisted format.
Uint8List capture({int bpm = 120, int map = 2}) {
  const state = 12, body = state + 3344;
  final work = Uint8List(body + 28 + 2352);
  final header = ByteData.sublistView(work);
  work.setAll(0, 'G1W1'.codeUnits);
  header.setUint32(4, 3344, Endian.little);
  header.setUint32(8, work.length - body, Endian.little);
  work.setAll(state, 'H1H1\x09'.codeUnits);
  work[state + 12] = bpm;
  work.setAll(body, 'H1LP'.codeUnits);
  work.setAll(body + 4, [2, 0, 2, 0, 96, 0, 0, 0]);
  work.setAll(body + 12, [0, 0, 60, 1, 1, 1, 99, 0]);
  work.setAll(body + 20, [48, 0, 60, 0, 1, 1, 0, 0]);
  work.setAll(body + 28, 'H1SG'.codeUnits);
  work[body + 28 + 10] = 1;
  work[body + 28 + 2060] = 1;

  final flash = Uint8List(1 << 20)..fillRange(0, 1 << 20, 255);
  ByteData page(int index, String tag, int id) {
    final start = 0xa3000 + 256 * index;
    flash.setAll(start, tag.codeUnits);
    return ByteData.sublistView(flash, start, start + 256)
      ..setUint64(8, id, Endian.little)
      ..setUint32(16, 0, Endian.little)
      ..setUint32(20, 0, Endian.little);
  }

  void seal(ByteData p) => p.setUint32(
    20,
    getCrc32(Uint8List.sublistView(p), 0x31504647),
    Endian.little,
  );
  seal(page(0, 'G1FSGFP1', 1)..setUint32(24, 0xa3, Endian.little));
  const parts = 4;
  final root = page(parts + 1, 'G1PG', parts + 2)
    ..setUint16(4, 0x102, Endian.little)
    ..setUint16(6, 64 + 11 * parts, Endian.little)
    ..setUint32(24, work.length, Endian.little)
    ..setUint32(28, getCrc32(work), Endian.little)
    ..setUint8(32, parts);
  for (var i = 0; i < parts; i++) {
    final start = i * 1640, end = min(start + 1640, work.length);
    // Runs of identical bytes fit each sparse fragment in a single page.
    final coded = <int>[];
    for (var at = start; at < end;) {
      var n = 1;
      while (n < 128 && at + n < end && work[at] == work[at + n]) {
        n++;
      }
      coded.addAll([0x80 | (n - 1), work[at]]);
      at += n;
    }
    final data = page(i + 1, 'G1PG', i + 2)
      ..setUint16(4, 0x101, Endian.little)
      ..setUint16(6, coded.length, Endian.little)
      ..setUint16(18, 65535, Endian.little);
    Uint8List.sublistView(data).setAll(24, coded);
    seal(data);
    final d = 88 + 11 * i;
    root
      ..setUint64(d, i + 2, Endian.little)
      ..setUint16(d + 8, end - start, Endian.little)
      ..setUint8(d + 10, 1);
  }
  seal(root);
  final manifest = utf8.encode(
    jsonEncode({
      'schema': 1,
      'model': 'FM-1',
      'firmware': 'G1',
      'source': 'G1 USB-MIDI',
      'identity': 'FM-1_471000200',
      'version': '0.2.0',
      'flash_read': true,
      'map': map,
      'protocol': 1,
      'session': 1,
      'page_size': 256,
      'size': flash.length,
      'sha256': sha256.convert(flash).toString(),
      'crc32': getCrc32(flash),
    }),
  );
  final zip = Archive()
    ..addFile(ArchiveFile('flash.bin', flash.length, flash))
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(
      ArchiveFile(
        'manifest.sha256',
        64,
        sha256.convert(manifest).toString().codeUnits,
      ),
    );
  return Uint8List.fromList(ZipEncoder().encode(zip)!);
}
