import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// One active preparation. Use `await renderer.prepare(library.root, song.project)`
/// for both playback and delivery. Keep the returned file in place. Call
/// `cancel()` on suspension or revision change, await the old future before
/// preparing again, and `dispose()` at teardown.
class H1Render {
  static const _channel = MethodChannel('fm1/render');
  bool _disposed = false;
  bool _busy = false;
  bool _cancelled = false;
  String? _request;

  /// [root] is Library.root (Android filesDir/fm1).
  Future<File> prepare(Directory root, Uint8List project) async {
    if (!Platform.isAndroid) throw UnsupportedError('H1 requiere Android');
    if (_disposed || _busy) throw StateError('H1 no disponible');
    if (project.isEmpty || project.length > 4 * 1024 * 1024) {
      throw const FormatException('Proyecto H1 inválido');
    }
    _busy = true;
    _cancelled = false;
    Directory? request;
    try {
      final bytes = Uint8List.fromList(project);
      final cache = Directory('${root.path}/render-v1');
      await cache.create();
      if (await FileSystemEntity.isLink(cache.path)) {
        throw const FileSystemException('Caché H1 inválida');
      }
      request = await cache.createTemp('request-');
      final id = request.path.split('/').last;
      await File('${request.path}/project.json').writeAsBytes(bytes);
      _check();
      _request = id;
      final name = await _channel.invokeMethod<String>('prepare', id);
      _check();
      if (name == null || !RegExp(r'^[0-9a-f]{64}\.wav$').hasMatch(name)) {
        throw const FormatException('Resultado H1 inválido');
      }
      return File('${cache.path}/$name');
    } finally {
      _request = null;
      try {
        await request?.delete(recursive: true);
        _check();
      } finally {
        _busy = false;
      }
    }
  }

  void _check() {
    if (_cancelled) {
      throw PlatformException(
        code: 'cancelled',
        message: 'Preparación cancelada',
      );
    }
  }

  void cancel() {
    if (!_busy || _cancelled) return;
    _cancelled = true;
    final id = _request;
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
  }
}
