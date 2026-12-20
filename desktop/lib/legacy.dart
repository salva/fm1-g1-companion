import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

const _meters = [(4, 4), (3, 4), (5, 4), (6, 8), (7, 8)];
const _ppq = 96;
const _maxBlob = 12 + 8 * 65535;

typedef LegacyEvent = ({int tick, int note, bool on, int velocity});

String _trackName(int version, int key) {
  final layer = key >> 8;
  final part = key & 255;
  final names = 'COZY ORBIT KOI HAUNT TIDE PIP BONK URCHIN TWANG LAVA KNOT INK BARD TURBO TILT PLUNK'
      .split(' ');
  final prefix = layer == 0 ? '' : 'Capa $layer - ';
  if (version == 2 &&
      part >= 1 &&
      part <= 144 &&
      (part % 9 != 0 || part == 90)) {
    return '$prefix${names[(part - 1) ~/ 9]} ${(part - 1) % 9 + 1}';
  }
  if (version == 1 && part >= 128 && part < 240) {
    return '$prefix${names[(part - 128) ~/ 8]} ${(part - 128) % 8 + 1}';
  }
  return '${prefix}H1 ($part)';
}

Uint8List _unpack(Uint8List raw, int pos, int end) {
  final bytes = BytesBuilder();
  while (pos < end) {
    var mask = raw[pos++];
    if (pos == end) throw const FormatException('Faltan datos SysEx');
    for (var bit = 0; bit < 7 && pos < end; bit++) {
      bytes.addByte(raw[pos++] | ((mask & 1) << 7));
      mask >>= 1;
    }
    if (mask != 0) throw const FormatException('Máscara SysEx incorrecta');
  }
  return bytes.takeBytes();
}

int _crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
    }
  }
  return crc ^ 0xffffffff;
}

/// H/D/E de fm1/loop.py. Cada trama reinicia el empaquetado de 7 bits.
LegacyLoop decodeLegacy(Uint8List raw) {
  Uint8List? meta;
  final data = BytesBuilder(copy: false);
  var chunk = 0;
  var pos = 0;
  while (pos < raw.length) {
    final end = raw.indexOf(0xf7, pos);
    if (end < pos + 5 ||
        raw[pos] != 0xf0 ||
        raw[pos + 1] != 0x7d ||
        raw[pos + 2] != 0x68 ||
        raw[pos + 3] != 0x31) {
      throw const FormatException('Trama H1 incompleta o desconocida');
    }
    final kind = raw[pos + 4];
    final start = pos + 5;
    pos = end + 1;
    for (var i = start; i < end; i++) {
      if (raw[i] > 127) {
        throw const FormatException('Datos SysEx fuera de rango');
      }
    }
    if (kind == 0x58) throw const FormatException('H1 canceló el envío');
    if (kind == 0x48 && meta == null) {
      meta = _unpack(raw, start, end);
      if (meta.length != 58 || meta.first != 1) {
        throw const FormatException('Cabecera H1 no compatible');
      }
    } else if (kind == 0x44 && meta != null) {
      if (end - start < 4 || raw[start] + 128 * raw[start + 1] != chunk) {
        throw FormatException('Se esperaba el bloque $chunk');
      }
      data.add(_unpack(raw, start + 2, end));
      if (data.length > _maxBlob) {
        throw const FormatException('H1LP demasiado largo');
      }
      chunk++;
    } else if (kind == 0x45 && meta != null && pos == raw.length) {
      final blob = data.takeBytes();
      final check = _unpack(raw, start, end);
      if (blob.length !=
              ByteData.sublistView(meta).getUint32(54, Endian.little) ||
          check.length != 4 ||
          ByteData.sublistView(check).getUint32(0, Endian.little) !=
              _crc32(blob)) {
        throw const FormatException('Longitud o CRC-32 incorrectos');
      }
      return LegacyLoop._parse(meta, blob);
    } else {
      throw const FormatException('Secuencia de tramas H1 inesperada');
    }
  }
  throw const FormatException('Falta el final del envío H1');
}

class LegacyLoop {
  final int version, bpm, ticks;
  final (int, int) meter;
  final Map<String, List<LegacyEvent>> tracks;

  LegacyLoop._(this.version, this.bpm, this.ticks, this.meter, this.tracks);

  factory LegacyLoop._parse(Uint8List meta, Uint8List blob) {
    final data = ByteData.sublistView(blob);
    int word(int i) => data.getUint16(i, Endian.little);
    if (blob.length < 12 ||
        String.fromCharCodes(blob, 0, 4) != 'H1LP' ||
        (blob[4] != 1 && blob[4] != 2)) {
      throw const FormatException('Formato H1LP no compatible');
    }
    if (blob.length != 12 + word(6) * 8 ||
        meta[1] == 0 ||
        meta[2] >= _meters.length) {
      throw const FormatException('Datos del bucle incorrectos');
    }
    final groups = <int, List<LegacyEvent>>{};
    for (var i = 12; i < blob.length; i += 8) {
      final layer = blob[i + 5], note = blob[i + 2], velocity = blob[i + 6];
      if (layer > 16 || note > 127 || velocity > 127) {
        throw const FormatException('Evento H1LP fuera de rango');
      }
      final part = layer == 0 ? blob[i + 4] : meta[5 + layer];
      (groups[(layer << 8) | part] ??= []).add((
        tick: word(i),
        note: note,
        on: blob[i + 3].isOdd,
        velocity: velocity == 0 ? 127 : velocity,
      ));
    }
    return LegacyLoop._(blob[4], meta[1], word(8), _meters[meta[2]], {
      for (final key in groups.keys.toList()..sort())
        _trackName(blob[4], key): groups[key]!,
    });
  }

  /// Una vuelta, SMF tipo 1. Conserva el orden original a igualdad de tick.
  Uint8List midi() {
    final tempo = 60000000 ~/ bpm;
    if (tempo > 0xffffff) {
      throw const FormatException('Tempo no representable en MIDI');
    }
    final count = tracks.length + 1;
    final output = BytesBuilder();
    void chunk(String tag, List<int> bytes) {
      final size = ByteData(4)..setUint32(0, bytes.length);
      output.add(tag.codeUnits);
      output.add(size.buffer.asUint8List());
      output.add(bytes);
    }

    chunk('MThd', [0, 1, count >> 8, count & 255, 0, _ppq]);
    chunk('MTrk', [
      0,
      0xff,
      3,
      2,
      ...'H1'.codeUnits,
      0,
      0xff,
      0x51,
      3,
      tempo >> 16,
      (tempo >> 8) & 255,
      tempo & 255,
      0,
      0xff,
      0x58,
      4,
      meter.$1,
      meter.$2 == 4 ? 2 : 3,
      24,
      8,
      ..._delta(ticks),
      0xff,
      6,
      3,
      ...'END'.codeUnits,
      0,
      0xff,
      0x2f,
      0,
    ]);
    for (final (index, track) in tracks.entries.indexed) {
      var channel = index % 15;
      if (channel >= 9) channel++; // Evitar la percusión de General MIDI.
      final bytes = [0, 0xff, 3, track.key.length, ...track.key.codeUnits];
      final held = <int>{};
      var last = 0, status = 0;
      void emit(int tick, int note, int velocity) {
        final next = (velocity == 0 ? 0x80 : 0x90) | channel;
        bytes.addAll([
          ..._delta(tick - last),
          if (status != next) next,
          note,
          velocity,
        ]);
        last = tick;
        status = next;
      }

      final events = track.value.indexed.toList()
        ..sort((a, b) {
          final order = a.$2.tick.compareTo(b.$2.tick);
          return order == 0 ? a.$1.compareTo(b.$1) : order;
        });
      for (final (_, e) in events) {
        if (held.remove(e.note)) emit(e.tick, e.note, 0);
        if (e.on) {
          emit(e.tick, e.note, e.velocity);
          held.add(e.note);
        }
      }
      for (final note in held.toList()..sort()) {
        emit(ticks < last ? last : ticks, note, 0);
      }
      chunk('MTrk', [...bytes, 0, 0xff, 0x2f, 0]);
    }
    return output.takeBytes();
  }
}

// H1LP usa posiciones de 16 bits: bastan tres grupos VLQ.
List<int> _delta(int n) => [
  if (n >= 16384) 128 | (n >> 14),
  if (n >= 128) 128 | ((n >> 7) & 127),
  n & 127,
];

Future<void> inspectLegacy(BuildContext context) async {
  LegacyLoop? validated;
  try {
    final source = await openFile(
      confirmButtonText: 'Inspeccionar bucle',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'H1 SysEx', extensions: ['syx']),
      ],
    );
    if (source == null) return;
    // Incluso 16384 bloques D con sus máscaras caben en 1 MiB.
    if (await source.length() > 1024 * 1024) {
      throw const FormatException('Archivo demasiado grande para un bucle H1');
    }
    final loop = decodeLegacy(await source.readAsBytes());
    validated = loop;
    if (!context.mounted) return;
    final export = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('H1 · Bucle parcial'),
        content: SizedBox(
          width: 540,
          height: 420,
          child: ListView(
            children: [
              SelectableText(
                '${source.name} · H1LP v${loop.version} · CRC-32 correcto\n'
                'El CRC no cubre los metadatos de cabecera.\n'
                '${loop.bpm} BPM · ${loop.meter.$1}/${loop.meter.$2} · ${loop.ticks} ticks · '
                '${(loop.ticks * 60 / (_ppq * loop.bpm)).toStringAsFixed(2)} s\n\n'
                'Conserva el .syx original. No es una copia restaurable. '
                'No incluye STEP, arreglo SONG ni mezcla completa. '
                'El MIDI contiene sólo las notas del bucle, sin los timbres del H1.\n',
              ),
              for (final track in loop.tracks.entries)
                ExpansionTile(
                  title: Text(
                    '${track.key} · ${track.value.where((e) => e.on).length} notas',
                  ),
                  children: [
                    SizedBox(
                      height: 180,
                      child: ListView.builder(
                        primary: false,
                        itemCount: track.value.length,
                        itemBuilder: (_, i) {
                          final e = track.value[i];
                          return Text(
                            'Tick ${e.tick} · Nota ${e.note} · ${e.on ? "Inicio · Velocidad ${e.velocity}" : "Fin"}',
                          );
                        },
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Exportar MIDI parcial'),
          ),
        ],
      ),
    );
    if (export != true) return;
    final bytes = loop.midi();
    final destination = await getSaveLocation(
      suggestedName: 'bucle-parcial.mid',
    );
    if (destination == null) return;
    final path = destination.path;
    final file = File(path.toLowerCase().endsWith('.mid') ? path : '$path.mid');
    await file.create(exclusive: true);
    await file.writeAsBytes(bytes, flush: true);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('MIDI parcial guardado: ${file.path}')),
      );
    }
  } catch (error) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          validated == null
              ? 'H1 · Material no validado'
              : 'No se pudo exportar el MIDI',
        ),
        content: SelectableText(
          validated == null
              ? '$error\nConserva el .syx por separado y repite la descarga. No lo uses como copia.'
              : '$error\nElige un archivo nuevo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}
