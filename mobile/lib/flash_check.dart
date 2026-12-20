import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _Inspect = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size);

class FlashCheck {
  final Map<String, dynamic> report;
  final DateTime at;
  FlashCheck(this.report) : at = DateTime.now();
  String? get error => report['error'];
  String? get digest => report['sha256'];
  String get description =>
      error ??
      [
        '${report['model'] ?? 'Modelo no declarado'} · ${report['size']} bytes',
        if (report['external'] == true)
          'M-Flasher · SHA-256 coincide'
        else if (report['checked'] == true)
          'Manifiesto comprobado · ${report['source'] ?? 'Origen no declarado'}'
        else
          'Imagen sin referencia',
        'SHA-256 de imagen: $digest',
        'Verificación: $at',
        'Compatibilidad musical: requiere abrir la toma.',
      ].join('\n');
}

Future<FlashCheck> inspectFlash(String path) => Isolate.run(() {
  final bundled = File(
    '${File(Platform.resolvedExecutable).parent.path}/lib/libfm1_h1.so',
  );
  final lib = Platform.isIOS
      ? DynamicLibrary.process()
      : DynamicLibrary.open(
          Platform.isLinux
              ? (bundled.existsSync()
                    ? bundled.path
                    : '../target/release/libfm1_h1.so')
              : 'libfm1_h1.so',
        );
  final inspect = lib
      .lookupFunction<
        _Inspect,
        int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
      >('fm1_catalog_inspect');
  return using((arena) {
    final name = path.toNativeUtf8(allocator: arena);
    final out = arena<Uint8>(2048);
    final n = inspect(name.cast(), name.length, out, 2048);
    if (n <= 0 || n > 2048) throw const FormatException();
    return FlashCheck(jsonDecode(utf8.decode(out.asTypedList(n))));
  });
});
