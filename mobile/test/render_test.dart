import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/render.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('fm1/render');
  late Directory root, cache;
  late G1Render renderer;
  late DateTime now;
  String key(int i) => i.toRadixString(16).padLeft(64, '0');
  File wav(int i) => File('${cache.path}/${key(i)}.wav');
  File stamp(int i) => File('${cache.path}/${key(i)}.sha256');
  Future<File> prepare(int i) =>
      renderer.prepare(root, Uint8List.fromList([i]));
  Future<String> render(MethodCall call) async {
    final project = File('${cache.path}/${call.arguments}/project.json');
    final i = (await project.readAsBytes()).single;
    if (!wav(i).existsSync()) {
      wav(i).writeAsBytesSync([i]);
      stamp(i).writeAsBytesSync(Uint8List(32));
    }
    now = now.add(const Duration(seconds: 1));
    return '${key(i)}.wav';
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('render-test-');
    cache = Directory('${root.path}/render-v1')..createSync();
    now = DateTime.now();
    renderer = G1Render.test(() => now);
    messenger.setMockMethodCallHandler(channel, render);
  });
  tearDown(() {
    renderer.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    root.deleteSync(recursive: true);
  });

  test(
    'cancel/replay waits for death; cancelling a waiter does not open the gate',
    () async {
      final first = Completer<String>();
      final started = Completer<String>();
      final cancelled = <String>[];
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') {
          cancelled.add(call.arguments as String);
          return null;
        }
        if (++calls == 1) {
          started.complete(call.arguments as String);
          return first.future;
        }
        return render(call);
      });
      final stopped = throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
      );
      final old = expectLater(prepare(1), stopped);
      final id = await started.future;
      renderer.cancel();
      final waiting = expectLater(prepare(2), stopped);
      renderer.cancel();
      final next = prepare(3);
      await waiting;
      expect(calls, 1);
      expect(cancelled, [id]);
      expect(Directory('${cache.path}/$id').existsSync(), isTrue);
      first.complete('${key(1)}.wav');
      await old;
      expect((await next).path, wav(3).path);
      expect(calls, 2);
      expect(cache.listSync().whereType<Directory>(), isEmpty);
    },
  );

  test('LRU counts hits, removes pairs and preserves delivery pins and unrelated files', () async {
    final owner = G1Render.test(() => now);
    addTearDown(owner.dispose);
    final delivery = await owner.prepare(root, Uint8List.fromList([0]));
    final attachment = File('${root.path}/cancion.wav')
      ..writeAsStringSync('audio');
    for (var i = 1; i <= 5; i++) {
      await prepare(i);
    }
    await prepare(1);
    await prepare(6);
    expect(wav(1).existsSync(), isTrue);
    expect(wav(2).existsSync(), isFalse);
    expect(stamp(2).existsSync(), isFalse);
    expect(delivery.existsSync(), isTrue);
    expect(cache.listSync(), hasLength(12));
    owner.dispose();
    await prepare(7);
    expect(delivery.existsSync(), isFalse);
    expect(attachment.readAsStringSync(), 'audio');
  });

  test(
    'byte budget evicts unpinned large files even below count limit',
    () async {
      await prepare(1);
      await prepare(2);
      final large = wav(1).openSync(mode: FileMode.write);
      large.truncateSync(256 * 1024 * 1024);
      large.closeSync();
      await prepare(3);
      expect(wav(1).existsSync(), isFalse);
      expect(stamp(1).existsSync(), isFalse);
      expect(wav(3).existsSync(), isTrue);
    },
  );

  test(
    'reclaims expired requests only with a known layout; ignores links',
    () async {
      final stale = cache.createTempSync('request-');
      File('${stale.path}/audio.partial').createSync();
      final foreign = cache.createTempSync('request-');
      File('${foreign.path}/other').createSync();
      final linked = cache.createTempSync('request-');
      Link('${linked.path}/project.json').createSync('${foreign.path}/other');
      final fresh = cache.createTempSync('request-');
      final recent = File('${fresh.path}/project.json')..createSync();
      await prepare(1);
      expect(stale.existsSync(), isTrue);
      now = now.add(const Duration(hours: 2));
      recent.setLastModifiedSync(now);
      await prepare(2);
      expect(stale.existsSync(), isFalse);
      expect(foreign.existsSync(), isTrue);
      expect(linked.existsSync(), isTrue);
      expect(fresh.existsSync(), isTrue);
    },
  );
}
