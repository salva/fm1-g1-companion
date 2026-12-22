import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Status = Int32 Function(Int64);
typedef _Read = Int64 Function(Int64, Uint32, Pointer<Uint8>, Size);
typedef _Open = Int64 Function(Pointer<Uint8>, Size);
typedef _Apply = Int64 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size);

class Song {
  final Map<String, dynamic> info;
  final Uint8List project, midi;
  final bool _validated;
  Song(this.info, this.project, this.midi) : _validated = false;
  Song._native(this.info, Uint8List bytes, this.midi)
    : project = bytes.asUnmodifiableView(),
      _validated = info['can_share_project'] == true;

  bool get canShareProject =>
      _validated && project.isNotEmpty && project.length <= 4 * 1024 * 1024;
}

class AbiError implements Exception {
  final int code;
  final String? message;
  AbiError(this.code, [this.message]);
  @override
  String toString() => switch (code) {
    2 => 'Operación cancelada.',
    -1 => 'Entrada no válida. Comprueba el tamaño (máximo 4 MiB).',
    -2 => 'Hay otra operación en curso.',
    -4 => 'Archivo ilegible o integridad incorrecta.',
    -5 => 'Proyecto o perfil G1W1 incompatible.',
    -6 => 'No se pudo preparar la exportación.',
    -9 => message ?? 'No se pudo aplicar el cambio.',
    _ => 'Error de la biblioteca G1 ($code).',
  };
}

class Abi {
  final DynamicLibrary _lib;
  Abi({DynamicLibrary? library})
    : _lib =
          library ??
          (Platform.isIOS
              ? DynamicLibrary.process()
              : DynamicLibrary.open(
                  Platform.isLinux
                      ? '${File(Platform.resolvedExecutable).parent.path}/lib/libg1_core.so'
                      : 'libg1_core.so',
                )) {
    if (_lib.lookupFunction<Uint32 Function(), int Function()>(
          'fm1_abi_version',
        )() !=
        1) {
      throw StateError('ABI G1 incompatible');
    }
  }
  late final _open = _lib
      .lookupFunction<_Open, int Function(Pointer<Uint8>, int)>('fm1_v1_open');
  late final _apply = _lib
      .lookupFunction<
        _Apply,
        int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
      >('fm1_v1_apply');
  late final _poll = _lib.lookupFunction<_Status, int Function(int)>(
    'fm1_v1_poll',
  );
  late final _cancel = _lib.lookupFunction<_Status, int Function(int)>(
    'fm1_v1_cancel',
  );
  late final _close = _lib.lookupFunction<_Status, int Function(int)>(
    'fm1_v1_close',
  );
  late final _read = _lib
      .lookupFunction<_Read, int Function(int, int, Pointer<Uint8>, int)>(
        'fm1_v1_read',
      );
  int? _active;

  void cancel() {
    final id = _active;
    if (id != null) _cancel(id);
  }

  Uint8List _copy(int id, int kind) => using((arena) {
    final size = _read(id, kind, nullptr, 0);
    if (kind == 3 && size == 0) return Uint8List(0);
    if (size <= 0) throw AbiError(size);
    final out = arena<Uint8>(size);
    final written = _read(id, kind, out, size);
    if (written != size) throw AbiError(written);
    return Uint8List.fromList(out.asTypedList(size));
  });

  Future<Song> load(String path) async {
    if (!path.endsWith('.json') && !path.endsWith('.zip')) throw AbiError(-4);
    final id = using((arena) {
      final name = path.toNativeUtf8(allocator: arena);
      return _open(name.cast(), name.length);
    });
    return _result(id);
  }

  Future<Song> apply(Uint8List project, Map<String, dynamic> action) async {
    final command = utf8.encode(jsonEncode(action));
    const limit = 4 * 1024 * 1024;
    if (project.isEmpty || project.length > limit || command.length > limit) {
      throw AbiError(-1);
    }
    final id = using((arena) {
      Pointer<Uint8> copy(Uint8List data) {
        final buffer = arena<Uint8>(data.length);
        buffer.asTypedList(data.length).setAll(0, data);
        return buffer;
      }

      return _apply(
        copy(project),
        project.length,
        copy(command),
        command.length,
      );
    });
    return _result(id);
  }

  Future<Song> _result(int id) async {
    if (id <= 0) throw AbiError(id);
    _active = id;
    try {
      while (true) {
        final state = _poll(id);
        if (state == 1) break;
        if (state == -9) throw AbiError(state, utf8.decode(_copy(id, 4)));
        if (state != 0 && state != 3) throw AbiError(state);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final info =
          jsonDecode(utf8.decode(_copy(id, 1))) as Map<String, dynamic>;
      if (info['v'] != 1) throw AbiError(-8);
      return Song._native(info, _copy(id, 2), _copy(id, 3));
    } finally {
      _active = null;
      if (_close(id) != 0) throw AbiError(-8);
    }
  }
}
