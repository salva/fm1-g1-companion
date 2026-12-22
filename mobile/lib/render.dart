import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

class _Attempt {
  final cancelled = Completer<void>();
  String? request;

  void check() {
    if (cancelled.isCompleted) {
      throw PlatformException(
        code: 'cancelled',
        message: 'Preparación cancelada',
      );
    }
  }
}

/// One active preparation. Use `await renderer.prepare(library.root, song.project)`
/// for both playback and delivery. Keep the returned file in place. Call
/// `cancel()` on suspension or revision change and `dispose()` at teardown.
/// A new preparation after cancellation waits for the old worker to die.
class G1Render {
  static const _channel = MethodChannel('fm1/render');
  static Future<void> _tail = Future.value();
  static final _pins = <G1Render, String>{};
  static final _wav = RegExp(r'^[0-9a-f]{64}\.wav$');
  static final _stamp = RegExp(r'^[0-9a-f]{64}\.sha256$');
  static final _temporary = RegExp(r'^request-[a-zA-Z0-9]{6}$');
  final bool _supported;
  final DateTime Function() _now;
  bool _disposed = false;
  _Attempt? _pending;

  G1Render() : _supported = Platform.isAndroid, _now = DateTime.now;

  @visibleForTesting
  G1Render.test(this._now) : _supported = true;

  /// [root] is Library.root (Android filesDir/fm1).
  Future<File> prepare(Directory root, Uint8List project) async {
    if (!_supported) throw UnsupportedError('G1 requiere Android');
    if (_disposed || _pending != null) throw StateError('G1 no disponible');
    if (project.isEmpty || project.length > 4 * 1024 * 1024) {
      throw const FormatException('Proyecto G1 inválido');
    }
    final attempt = _pending = _Attempt();
    final previous = _tail;
    final done = Completer<void>();
    // Cancelling a waiter must not let the next request bypass its predecessor.
    _tail = previous.then((_) => done.future);
    try {
      final bytes = Uint8List.fromList(project);
      await Future.any([previous, attempt.cancelled.future]);
      attempt.check();
      final cache = Directory('${root.path}/render-v1');
      await cache.create();
      if (await FileSystemEntity.isLink(cache.path)) {
        throw const FileSystemException('Caché G1 inválida');
      }
      await _trim(cache);
      attempt.check();
      final request = await cache.createTemp('request-');
      final File output;
      try {
        final id = request.path.split('/').last;
        await File('${request.path}/project.json').writeAsBytes(bytes);
        attempt.check();
        attempt.request = id;
        final name = await _channel.invokeMethod<String>('prepare', id);
        attempt.check();
        if (name == null || !_wav.hasMatch(name)) {
          throw const FormatException('Resultado G1 inválido');
        }
        output = File('${cache.path}/$name');
      } finally {
        attempt.request = null;
        await request.delete(recursive: true);
      }
      attempt.check();
      await _trim(cache, current: output.path);
      attempt.check();
      _pins[this] = output.path;
      return output;
    } finally {
      if (_pending == attempt) _pending = null;
      done.complete();
    }
  }

  // Service lifetime is capped at 15 min. Only reclaim our exact mkdtemp
  // layout; links, unexpected children and other namespaces are off limits.
  Future<void> _reclaim(Directory dir, DateTime cutoff) async {
    if (!(await dir.stat()).modified.isBefore(cutoff)) return;
    const known = {'project.json', 'audio.partial', 'hash.partial'};
    final files = <File>[];
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File ||
          !known.contains(entry.uri.pathSegments.last) ||
          !(await entry.lastModified()).isBefore(cutoff)) {
        return;
      }
      files.add(entry);
    }
    for (final file in files) {
      await file.delete();
    }
    await dir.delete();
  }

  Future<void> _trim(Directory cache, {String? current}) async {
    final cutoff = _now().subtract(const Duration(hours: 1));
    final stamps = <String, File>{};
    final files = <String, File>{};
    await for (final entry in cache.list(followLinks: false)) {
      final name = entry.path.split('/').last;
      if (entry is Directory && current == null && _temporary.hasMatch(name)) {
        await _reclaim(entry, cutoff);
      } else if (entry is File && _wav.hasMatch(name)) {
        files[entry.path] = entry;
      } else if (entry is File && _stamp.hasMatch(name)) {
        stamps['${cache.path}/${name.substring(0, 64)}.wav'] = entry;
      }
    }
    final protected = {..._pins.values, ?current};
    for (final path in stamps.keys) {
      if (!files.containsKey(path) && !protected.contains(path)) {
        await stamps[path]!.delete();
      }
    }
    if (current != null) {
      if (!files.containsKey(current) || !stamps.containsKey(current)) {
        throw const FileSystemException('WAV G1 incompleto');
      }
      await stamps[current]!.setLastModified(_now());
    }
    var count = files.length;
    var total = 0;
    final lru = <({File wav, int size, DateTime used})>[];
    for (final file in files.values) {
      final stat = await file.stat();
      total += stat.size;
      if (!protected.contains(file.path)) {
        final used = await stamps[file.path]?.lastModified() ?? stat.modified;
        lru.add((wav: file, size: stat.size, used: used));
      }
    }
    lru.sort((a, b) => a.used.compareTo(b.used));
    for (final entry in lru) {
      if (count <= 6 && total <= 256 * 1024 * 1024) break;
      await entry.wav.delete();
      await stamps[entry.wav.path]?.delete();
      total -= entry.size;
      count--;
    }
  }

  void cancel() {
    final attempt = _pending;
    if (attempt == null) return;
    _pending = null;
    attempt.cancelled.complete();
    final id = attempt.request;
    if (id != null) unawaited(_cancel(id));
  }

  Future<void> _cancel(String id) async {
    try {
      await _channel.invokeMethod<void>('cancel', id);
    } on MissingPluginException {
      // The Activity has already disposed the native bridge.
    } on PlatformException {
      // prepare owns the terminal response.
    }
  }

  void dispose() {
    _disposed = true;
    cancel();
    _pins.remove(this);
  }
}
