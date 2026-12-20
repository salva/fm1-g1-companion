import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';

import 'abi_test.dart' show image;

void main() {
  final abi = Abi(
    library: DynamicLibrary.open('../target/release/libfm1_h1.so'),
  );
  late Directory dir;
  late Song original;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final bin = await File('${dir.path}/base.bin').writeAsBytes(image());
    original = await abi.load(bin.path);
  });

  test('editar ambos patrones, arreglo y mezcla; reabrir por FFI', () async {
    expect(original.canShareProject, isTrue);
    expect(() => original.project[0] = 0, throwsUnsupportedError);
    final info = original.info['song'];
    expect(info['loop_notes'].single['duration'], 48);
    expect(info['palette'], isNotEmpty);
    expect(info['step_options'], isNotEmpty);
    expect(info['delivery']['midi_bytes'], original.midi.length);
    final revised = await abi.apply(original.project, {
      'op': 'revise',
      'changes': [
        {'op': 'mix', 'layer': 1, 'volume': 75},
        {
          'op': 'note',
          'layer': 1,
          'tick': 48,
          'duration': 20,
          'note': 71,
          'velocity': 77,
        },
        {'op': 'song', 'enabled': true},
        {'op': 'duplicate', 'section': 1},
      ],
    });
    expect(revised.info['attacks'], 4);
    expect(revised.info['song']['music']['layers'].single['attenuation'], 25);
    final step = await abi.apply(revised.project, {
      'op': 'sequence',
      'mode': 'step',
      'bpm': 150,
      'swing': 60,
      'bars': 2,
      'grid': 16,
    });
    expect(step.info['attacks'], 0);
    expect(step.info['song']['bpm'], 150);
    final put = {
      'op': 'step',
      'step': 1,
      'slot': 8,
      'layer': 1,
      'note': 72,
      'velocity': 90,
      'clear': false,
    };
    final pattern = await abi.apply(step.project, put);
    expect(pattern.info['attacks'], 2);
    final moved = await abi.apply(pattern.project, {
      'op': 'transpose',
      'layer': 1,
      'semitones': -12,
    });
    expect(moved.info['song']['music']['steps'].single['note'], 60);
    expect(
      moved.info['song']['loop_notes'],
      revised.info['song']['loop_notes'],
    );
    final erased = await abi.apply(moved.project, {...put, 'clear': true});
    expect(erased.info['song']['music']['steps'], isEmpty);
    final loop = await abi.apply(erased.project, {
      'op': 'sequence',
      'mode': 'loop',
    });
    expect(loop.canShareProject, isTrue);
    final file = await File('${dir.path}/edit.json').writeAsBytes(loop.project);
    final reopened = await abi.load(file.path);
    expect(reopened.info, loop.info);
    expect(reopened.midi, loop.midi);
    expect(original.info['attacks'], 1);
  });

  test(
    'extras privados sobreviven a la edición sin habilitar la entrega',
    () async {
      final file = File('${dir.path}/foreign.json');
      for (final path in [
        ['private'],
        ['h1', 'owner'],
        ['source', 'state', 'private'],
        ['source', 'record', 'secuencia'],
        ['source', 'sha256'],
      ]) {
        final doc = jsonDecode(utf8.decode(original.project));
        dynamic parent = doc;
        for (final key in path.take(path.length - 1)) {
          parent = parent[key];
        }
        parent[path.last] = {
          'secret': ['/private/name'],
        };
        await file.writeAsString(jsonEncode(doc));
        final foreign = await abi.load(file.path);
        expect(foreign.canShareProject, isFalse);
        final edit = await abi.apply(foreign.project, {
          'op': 'sequence',
          'bpm': 122,
        });
        expect(edit.canShareProject, isFalse);
        expect(edit.midi, isNotEmpty);
        expect(jsonEncode(edit.info), isNot(contains('private/name')));
        doc['music']['tempo'] = 122;
        expect(jsonDecode(utf8.decode(edit.project)), doc);
      }
      await expectLater(
        abi.apply(Uint8List((4 << 20) + 1), {'op': 'sequence', 'bpm': 120}),
        throwsA(isA<AbiError>()),
      );
    },
  );

  test('errores sin rutas, lote atómico y cierre del job', () async {
    for (final command in <Map<String, dynamic>>[
      {'op': 'sequence', 'bpm': 241},
      {'op': 'sequence', 'mode': '/private/name'},
      {'op': 'sequence', 'bpm': 150, '/private/name': false},
      {
        'op': 'revise',
        'changes': [
          {'op': 'mix', 'layer': 1, 'mute': true},
          {'op': 'delete_note', 'layer': 1, 'event': 100},
        ],
      },
    ]) {
      await expectLater(
        abi.apply(original.project, command),
        throwsA(
          isA<AbiError>()
              .having((e) => e.code, 'código', -9)
              .having(
                (e) => e.toString(),
                'mensaje',
                isNot(contains('/private/name')),
              ),
        ),
      );
    }
    final song = await abi.apply(original.project, {
      'op': 'sequence',
      'bpm': 200,
    });
    expect(song.info['attacks'], 1);
  });
}
