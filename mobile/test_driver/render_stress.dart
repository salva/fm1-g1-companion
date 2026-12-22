import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fm1_mobile/library.dart';
import 'package:fm1_mobile/render.dart';

import 'capture.dart';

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
    // G1Render trims its own cache. Require a dedicated, clean install.
    if (await FileSystemEntity.isLink(cache.path) ||
        (await cache.exists() && !await cache.list().isEmpty)) {
      throw StateError('Use a fresh stress app: existing render cache');
    }
    final tmp = await Directory.systemTemp.createTemp('fm1-stress-');
    final zip = File('${tmp.path}/test.zip');
    Future<Uint8List> project(int bpm) async {
      await zip.writeAsBytes(capture(bpm: bpm));
      return (await library.abi.load(zip.path)).project;
    }

    final Uint8List a, b;
    try {
      a = await project(120);
      b = await project(160);
    } finally {
      if (await zip.exists()) await zip.delete();
      await tmp.delete();
    }

    String? hashA, hashB;
    for (cycle = 1; cycle <= 100; cycle++) {
      final renderer = G1Render();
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
