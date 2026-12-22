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
  String? get error =>
      report['error'] ??
      (report['checked'] == true &&
              report['source'] == 'G1 USB-MIDI' &&
              report['firmware'] == 'G1' &&
              const {2, 3, 4}.contains(report['map']) &&
              report['size'] == 1048576 &&
              report['sha256'] is String
          ? null
          : 'Se requiere una captura ZIP G1 verificada (mapa 2, 3 o 4).');
  String? get digest => error == null ? report['sha256'] : null;
  String get description =>
      error ??
      [
        '${report['model'] ?? 'Modelo no declarado'} · ${report['size']} bytes',
        'Manifiesto G1 USB-MIDI comprobado · mapa ${report['map']}',
        'SHA-256 de imagen: $digest',
        'Verificación: $at',
        'Compatibilidad musical: requiere abrir la toma.',
      ].join('\n');
}

Future<FlashCheck> inspectFlash(String path) => Isolate.run(() {
  final bundled = File(
    '${File(Platform.resolvedExecutable).parent.path}/lib/libg1_core.so',
  );
  final lib = Platform.isIOS
      ? DynamicLibrary.process()
      : DynamicLibrary.open(
          Platform.isLinux
              ? (bundled.existsSync()
                    ? bundled.path
                    : '../target/release/libg1_core.so')
              : 'libg1_core.so',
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
