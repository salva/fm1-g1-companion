import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;

const g1Lab = bool.fromEnvironment('FM1_G1_LAB');
const midiChannel = MethodChannel('fm1/midi');
typedef Pair = ({int id, int input, int output});
typedef Step = Map<String, dynamic> Function(int id, List<int> data);

class _Protocol {
  final _call = DynamicLibrary.open('libg1_core.so')
      .lookupFunction<
        Int32 Function(Uint32, Pointer<Uint8>, Size),
        int Function(int, Pointer<Uint8>, int)
      >('fm1_g1_step');

  Map<String, dynamic> step(int id, List<int> data) => using((arena) {
    final buffer = arena<Uint8>(8192);
    buffer.asTypedList(8192).setAll(0, data);
    final count = _call(id, buffer, data.length);
    if (count < 1 || count > 8192) throw StateError('Sesión G1 no disponible');
    return jsonDecode(utf8.decode(buffer.asTypedList(count)));
  });
}

class DeviceLink {
  DeviceLink(this.pair);
  final Pair pair;
  final _generation = DateTime.now().microsecondsSinceEpoch;
  bool cancelled = false;
  bool publishing = false;

  Future<Map<String, dynamic>> run(
    Directory? root,
    void Function(String, int?) progress, {
    Step? fake,
  }) async {
    if (!g1Lab) throw UnsupportedError('Sólo enumeración');
    final step = fake ?? _Protocol().step;
    final session = {'generation': _generation};
    var id = 0, bytes = -1;
    var released = false, aborting = false;
    List<int> reply = [];
    try {
      await midiChannel.invokeMethod<void>('open', {
        ...session,
        'id': pair.id,
        'input': pair.input,
        'output': pair.output,
      });
      if (cancelled) throw const FormatException('Cancelado');
      id = step(0, utf8.encode(root?.path ?? ''))['id'];
      while (true) {
        final event = step(id, reply);
        reply = [];
        if (event['released'] == true) released = true;
        if (event['publishing'] == true) {
          publishing = true;
          progress('Verificando y guardando ZIP…', bytes);
        }
        if (event['error'] != null ||
            event['info'] != null ||
            event['take'] != null) {
          return event;
        }
        if (event['tx'] == null) {
          await Future<void>.delayed(const Duration(milliseconds: 8));
          continue;
        }
        final tx = Uint8List.fromList(List<int>.from(event['tx']));
        if (tx.length == 18) {
          final op = tx[5];
          aborting = op == 65;
          if (aborting) {
            progress('Liberando sesión…', bytes < 0 ? null : bytes);
          } else if (op == 82 || op == 69) {
            final n = event['bytes'] as int;
            if (n != bytes && n % 4096 == 0) {
              bytes = n;
              progress(
                op == 69 ? 'Esperando cierre y CRC…' : 'Leyendo flash…',
                n,
              );
            }
          }
        }
        if (cancelled && !aborting) {
          reply = [1];
          continue;
        }
        final frame = await midiChannel.invokeMethod<Uint8List>('exchange', {
          ...session,
          'tx': tx,
          'ms': event['ms'],
          'abort': Uint8List.fromList(List<int>.from(event['abort'])),
        });
        reply = cancelled && !aborting ? [1] : frame ?? [2];
      }
    } finally {
      try {
        if (id != 0) step(id, [3]);
      } finally {
        final wait =
            await midiChannel.invokeMethod<int>('close', {
              ...session,
              'released': released,
            }) ??
            0;
        if (wait > 0) {
          progress('Esperando caducidad de la sesión…', null);
          await Future<void>.delayed(Duration(milliseconds: wait));
        }
      }
    }
  }
}
