import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/render.dart';

// Same synthetic 96-tick C4 as abi_test.dart, with selectable tempo.
Uint8List image(int bpm) {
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
  b[state + 268] = bpm;
  word(state + 16, crc(state + 256, 3344));
  word(state + 28, crc(state, 28));
  b.setAll(ring, 'H1LR'.codeUnits);
  word(ring + 4, 1);
  word(ring + 8, len);
  b.fillRange(body, body + len, 0);
  b.setAll(body, 'H1LP'.codeUnits);
  b.setAll(body + 4, [2, 0, 2, 0, 96, 0, 0, 0]);
  b.setAll(body + 12, [0, 0, 60, 1, 1, 1, 99, 0]);
  b.setAll(body + 20, [48, 0, 60, 0, 1, 1, 0, 0]);
  b.setAll(body + 28, 'H1SG'.codeUnits);
  b[body + 28 + 10] = 1;
  b[body + 28 + 2060] = 1;
  word(ring + 12, crc(body, len));
  return b;
}

String pcmHash(Uint8List wav) {
  // Hound can emit an extended fmt chunk for 24-bit stereo.
  final data = ByteData.sublistView(wav);
  for (var i = 12; i + 8 <= wav.length;) {
    final size = data.getUint32(i + 4, Endian.little);
    if (String.fromCharCodes(wav, i, i + 4) == 'data') {
      if (size % 6 != 0 || i + 8 + size != wav.length) break;
      final pcm = Uint8List.sublistView(wav, i + 8);
      if (!pcm.any((x) => x != 0)) throw StateError('Silent PCM');
      return sha256.convert(pcm).toString();
    }
    i += 8 + size + (size & 1);
  }
  throw const FormatException('Invalid WAV data');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  var cycle = 0;
  var revision = 0;
  var phase = 'setup';
  try {
    debugPrint('FM1_STRESS START cycles=100');
    final library = await Library.open();
    final root = library.root;
    final cache = Directory('${root.path}/render-v1');
    // H1Render trims its own cache. Require a dedicated, clean install.
    if (await FileSystemEntity.isLink(cache.path) ||
        (await cache.exists() && !await cache.list().isEmpty)) {
      throw StateError('Use a fresh stress app: existing render cache');
    }
    final tmp = await Directory.systemTemp.createTemp('fm1-stress-');
    final bin = File('${tmp.path}/test.bin');
    Future<Uint8List> project(int bpm) async {
      await bin.writeAsBytes(image(bpm));
      return (await library.abi.load(bin.path)).project;
    }

    final Uint8List a, b;
    try {
      a = await project(120);
      b = await project(160);
    } finally {
      if (await bin.exists()) await bin.delete();
      await tmp.delete();
    }

    String? hashA, hashB;
    for (cycle = 1; cycle <= 100; cycle++) {
      final renderer = H1Render();
      Future<File> prepare(String label, Uint8List bytes) {
        phase = label;
        revision++;
        return renderer
            .prepare(root, bytes)
            .timeout(const Duration(minutes: 1));
      }

      Future<String> render(String label, Uint8List bytes) async {
        final wav = await prepare(label, bytes);
        try {
          return pcmHash(await wav.readAsBytes());
        } finally {
          await wav.delete();
        }
      }

      Future<void> reject(Uint8List bytes, String code) async {
        final result = prepare(code, bytes);
        final timer = code == 'cancelled'
            ? Timer(const Duration(milliseconds: 25), renderer.cancel)
            : null;
        try {
          await result;
          throw StateError('Expected $code');
        } on PlatformException catch (e) {
          if (e.code != code) rethrow;
        } finally {
          timer?.cancel();
        }
      }

      try {
        final first = await render('A', a);
        hashA ??= first;
        if (first != hashA) throw StateError('A changed: $first');
        final second = await render('B', b);
        hashB ??= second;
        if (second == hashA || second != hashB) {
          throw StateError('Unexpected B: $second');
        }
        if (cycle % 10 == 0) {
          await reject(b, 'cancelled');
          await reject(Uint8List.sublistView(b, 0, b.length ~/ 2), 'render');
        }
        final last = await render('A-return', a);
        if (last != hashA) throw StateError('A changed: $last');
        if (cycle == 1) debugPrint('FM1_STRESS PCM A=$hashA B=$hashB');
        debugPrint('FM1_STRESS cycle=$cycle/100 revision=$revision');
      } finally {
        renderer.dispose();
      }
    }
    debugPrint(
      'FM1_STRESS PASS cycles=100 renders=300 cancelled=10 invalid=10',
    );
  } catch (error, stack) {
    debugPrint('$stack');
    debugPrint(
      'FM1_STRESS FAIL cycle=$cycle rev=$revision phase=$phase $error',
    );
  }
}
