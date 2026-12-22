// Run with FM1_BRUMA=/.../Bruma.json and optionally FM1_REFERENCE=/.../dir
// in the environment (or --dart-define). Only private temporary copies change.
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/history.dart';

typedef Json = Map<String, dynamic>;
Json revise(List<Json> changes) => {'op': 'revise', 'changes': changes};
Json mix(int layer, Json values) => {'op': 'mix', 'layer': layer, ...values};
const note = {
  'op': 'note',
  'layer': 1,
  'tick': 48,
  'duration': 20,
  'note': 71,
  'velocity': 77,
};

// Decode the subset of SMF emitted by G1, including running status. Check
// actual attack/release times and conductor length independently of info.
class _Midi {
  final events = <(int tick, int key, int velocity)>[];
  int end = -1;
  int get attacks => events.where((e) => e.$3 > 0).length;
  _Midi(Song song) {
    final b = song.midi;
    var i = 0;
    int read(int n) {
      var v = 0;
      while (n-- > 0) {
        v = v * 256 + b[i++];
      }
      return v;
    }

    int variable() {
      var v = 0;
      for (var j = 0; j < 4; j++) {
        final x = b[i++];
        v = v * 128 + (x & 127);
        if (x < 128) return v;
      }
      fail('Delta MIDI inválido');
    }

    expect(read(4), 0x4d546864);
    expect(read(4), 6);
    expect(read(2), 1);
    final tracks = read(2);
    expect(read(2), 96);
    for (var t = 0; t < tracks; t++) {
      expect(read(4), 0x4d54726b);
      final length = read(4), stop = i + length;
      var tick = 0, status = 0;
      while (i < stop) {
        tick += variable();
        if (b[i] >= 128) status = b[i++];
        if (status == 255) {
          final type = b[i++], size = variable();
          if (type == 47 && t == 0) end = tick;
          i += size;
        } else {
          final op = status >> 4;
          if (op != 8 && op != 9) fail('Evento inesperado: $op');
          final key = b[i++], velocity = b[i++];
          events.add((tick, key, op == 9 ? velocity : 0));
        }
      }
      expect(i, stop);
    }
    expect(i, b.length);
    expect(end, greaterThan(0));
    expect(attacks, song.info['attacks']);
    expect(song.info['song']['delivery']['midi_bytes'], b.length);
  }
}

void main() {
  final bruma =
      Platform.environment['FM1_BRUMA'] ??
      const String.fromEnvironment('FM1_BRUMA');
  final reference =
      Platform.environment['FM1_REFERENCE'] ??
      const String.fromEnvironment('FM1_REFERENCE');
  final abi = Abi(
    library: DynamicLibrary.open('../target/release/libg1_core.so'),
  );
  late Directory root;
  late File take;
  late Song original, current;
  late History history;
  late String hash;
  Json info() => current.info['song'];
  Json music() => info()['music'];
  Future<History> reopen() => History.open(root, take, hash, original.project);
  Future<void> start(String source, {bool oddMeter = false}) async {
    root = await Directory.systemTemp.createTemp('fm1-flow-');
    addTearDown(() => root.delete(recursive: true));
    final folder = await root.createTemp('take-');
    take = await File(source).copy('${folder.path}/demo.json');
    if (oddMeter) {
      // Synthetic 7/8 fixture without an FX bank. Meter is read-only in-app.
      final doc = jsonDecode(await take.readAsString());
      final g1 = doc['g1'], record = List<int>.from(g1['record']);
      record[record.length - 2352 + 6] = 4;
      g1['record'] = record;
      g1['state'][456] = 0;
      g1['sha256'] = sha256.convert([
        ...List<int>.from(g1['state']),
        if (g1['sound_id'] != null)
          ...(ByteData(
            4,
          )..setUint32(0, g1['sound_id'], Endian.little)).buffer.asUint8List(),
        ...record,
      ]).toString();
      doc['music']['meter'] = [7, 8];
      doc['music']['arrangement'] = {
        'enabled': false,
        'known_layers': [],
        'parts': [],
      };
      await take.writeAsString(jsonEncode(doc));
    }
    hash = sha256.convert(await take.readAsBytes()).toString();
    original = current = await abi.load(take.path);
    history = await reopen();
    addTearDown(() async {
      expect(sha256.convert(await take.readAsBytes()).toString(), hash);
    });
  }

  Future<void> reload(Song expected) async {
    current = await abi.load(history.file.path);
    // Avoid dumping private project data in matcher diagnostics.
    expect(sha256.convert(current.project), sha256.convert(expected.project));
    expect(sha256.convert(current.midi), sha256.convert(expected.midi));
    expect(
      equals(expected.info['song']).matches(current.info['song'], {}),
      isTrue,
    );
    _Midi(current);
  }

  Future<void> edit(Json action) async {
    final result = await abi.apply(current.project, action);
    await history.commit(result.project, action['op']);
    await reload(result);
  }

  Future<void> reject(Json action) async {
    await expectLater(
      abi.apply(current.project, action),
      throwsA(isA<AbiError>().having((e) => e.code, 'código', -9)),
    );
    await reload(current);
  }

  group('Bruma · FFI', () {
    test(
      'M15–18 LOOP: coincidencias, edición por evento y rama de transposición',
      () async {
        await start(bruma);
        expect(_Midi(current).attacks, 216);
        final loop = info()['loop_notes'] as List, steps = music()['steps'];
        expect(loop, hasLength(40));
        expect(
          loop
              .where((n) => n['tick'] == 0 && n['note'] == 76)
              .map((n) => [n['layer'], n['velocity'], n['duration']]),
          [
            [5, 70, 180],
            [3, 90, 54],
          ],
        );
        await edit({'op': 'sequence', 'bpm': 40, 'swing': 100});
        expect(info()['duracion_segundos'], 96);
        expect(info()['loop_notes'], loop);
        await edit({'op': 'sequence', 'bpm': 240, 'swing': 0});
        expect(info()['duracion_segundos'], 16);
        await reject({'op': 'sequence', 'bpm': 241});
        await reject({'op': 'sequence', 'swing': 101});
        final base = current;
        await edit(revise([note]));
        final added = current, firstBranch = history.file;
        expect(_Midi(current).attacks, 222);
        expect(_Midi(current).events, containsAll([(48, 71, 77), (68, 71, 0)]));
        Json find(int pitch) => (info()['loop_notes'] as List).singleWhere(
          (n) => n['layer'] == 1 && n['note'] == pitch,
        );
        for (final change in [
          {'tick': 49},
          {'tick': 748},
          {'velocity': 0},
          {'duration': 0},
        ]) {
          await reject(
            revise([
              mix(1, {'volume': 0}),
              {...note, ...change},
            ]),
          );
        }
        await edit(
          revise([
            {
              ...note,
              'event': find(71)['event'],
              'tick': 100,
              'duration': 13,
              'note': 73,
              'velocity': 115,
            },
          ]),
        );
        expect(
          _Midi(current).events,
          containsAll([(100, 73, 115), (113, 73, 0)]),
        );
        await edit(
          revise([
            {'op': 'delete_note', 'layer': 1, 'event': find(73)['event']},
          ]),
        );
        expect(info()['loop_notes'], loop);
        expect(current.midi, base.midi);
        for (var i = 0; i < 2; i++) {
          await history.undo();
        }
        await reload(added);
        await history.undo();
        await reload(base);
        await edit({'op': 'transpose', 'layer': 1, 'semitones': 12});
        expect(info()['loop_notes'], [
          for (final n in loop)
            if (n['layer'] == 1) {...n, 'note': n['note'] + 12} else n,
        ]);
        expect(music()['steps'], steps);
        await reject({'op': 'transpose', 'layer': 1, 'semitones': 51});
        final second = current;
        await history.undo();
        history = await reopen();
        await history.redo();
        await reload(second);
        expect((await abi.load(firstBranch.path)).midi, added.midi);
      },
    );

    test(
      'M17 · 2048 eventos LOOP, rechazo sin perder la última revisión',
      () async {
        await start(bruma);
        // Bruma has 80 events. Four voices with 246 attack/release pairs each.
        for (final pitch in [0, 1, 126, 127]) {
          await edit(
            revise([
              for (var i = 0; i < 246; i++)
                {...note, 'tick': i * 3, 'duration': 1, 'note': pitch},
            ]),
          );
        }
        expect(music()['events'], hasLength(2048));
        await reject(revise([note]));
        expect(history.index, 4);
      },
    );

    test(
      'M15, M18–21 · 7/8, acorde oculto, rejillas y redondeo SONG',
      () async {
        await start(bruma, oddMeter: true);
        expect(info()['fx_index'], isNull);
        await reject(
          revise([
            {
              'op': 'effects',
              'fx': [10, 2, 80, 50],
            },
          ]),
        );
        final loop = info()['loop_notes'];
        const enable = {'op': 'song', 'enabled': true};
        await edit(revise([enable]));
        expect(music()['arrangement']['parts'], [
          [1, 2, 3, 4, 5],
        ]);
        await reject(
          revise([
            {'op': 'remove', 'section': 1},
          ]),
        );
        await edit(
          revise([
            {'op': 'duplicate', 'section': 1},
          ]),
        );
        const wide = {
          'op': 'sequence',
          'mode': 'step',
          'bars': 128,
          'grid': 32,
          'swing': 100,
        };
        await edit(wide);
        expect(info()['pasos_activos'], 56);
        expect(info()['compases_efectivos'], 2);
        expect(music()['bars'], 128);
        expect(_Midi(current).end, 1344);
        final before = current.midi;
        await edit({...wide, 'swing': 0});
        expect(current.midi, before);
        Json put(int slot) => {
          'op': 'step',
          'step': 56,
          'slot': slot,
          'note': 60 + slot,
          'velocity': 88,
          'layer': slot == 8 ? 0 : 1,
          'clear': false,
        };
        List chord() =>
            (music()['steps'] as List).where((n) => n['step'] == 55).toList();
        for (var slot = 1; slot <= 8; slot++) {
          await edit(put(slot));
        }
        expect(chord().map((n) => n['slot']), List.generate(8, (i) => i));
        await reject(put(9));
        await reject({...put(1), 'layer': 16});
        await edit({...put(2), 'note': 79});
        expect(chord()[1]['note'], 79);
        await edit({...put(2), 'clear': true});
        expect(chord(), hasLength(7));
        await edit({'op': 'sequence', 'bars': 1, 'grid': 8, 'swing': 100});
        expect(info()['pasos_activos'], 7);
        expect(_Midi(current).end, 705);
        await reject(put(2));
        await reject({'op': 'sequence', 'bars': 3});
        final hidden = chord();
        await edit({'op': 'transpose', 'layer': 1, 'semitones': -12});
        await edit(wide);
        expect(chord(), [
          for (final n in hidden)
            if (n['layer'] == 1) {...n, 'note': n['note'] - 12} else n,
        ]);
        expect(_Midi(current).events, contains((660, 49, 88)));
        await edit(
          revise([
            mix(2, {'solo': true}),
          ]),
        );
        expect(_Midi(current).events, contains((660, 68, 88)));
        expect(_Midi(current).events, isNot(contains((660, 49, 88))));
        await edit(
          revise([
            mix(2, {'solo': false}),
          ]),
        );
        await edit({'op': 'sequence', 'grid': 16, 'bars': 2});
        expect(info()['pasos_activos'], 28);
        await edit({...put(1), 'step': 1, 'slot': 8});
        expect(
          (music()['steps'] as List).any(
            (n) => n['step'] == 0 && n['slot'] == 7,
          ),
          isTrue,
        );
        final steps = music()['steps'];
        await edit({'op': 'sequence', 'mode': 'loop'});
        expect(info()['loop_notes'], loop);
        expect(music()['steps'], steps);
        expect(_Midi(current).attacks, 80);
      },
    );

    test(
      'M21–22 · partes vacías, límites, volumen, Solo > SONG > silencio',
      () async {
        await start(bruma);
        const duplicate = {'op': 'duplicate', 'section': 1},
            off = {'op': 'song', 'enabled': false};
        final arr = music()['arrangement'], events = music()['events'];
        await edit(
          revise([
            duplicate,
            for (final id in [1, 5])
              {'op': 'toggle', 'layer': id, 'section': 2},
            {'op': 'move', 'section': 2, 'to': 9},
          ]),
        );
        expect(music()['arrangement']['parts'], [...arr['parts'], []]);
        expect(music()['events'], events);
        expect(_Midi(current).end, 9 * 768);
        expect(_Midi(current).attacks, 216);
        await edit(
          revise([
            {'op': 'remove', 'section': 9},
          ]),
        );
        expect(current.midi, original.midi);
        await edit(revise(List.filled(8, duplicate)));
        expect(music()['arrangement']['parts'], hasLength(16));
        await reject(revise([duplicate]));
        await history.undo();
        await reload(original);
        await edit(
          revise([
            mix(1, {'volume': 0, 'mute': true}),
            mix(2, {'volume': 100}),
          ]),
        );
        expect(music()['layers'][0]['attenuation'], 100);
        expect(music()['layers'][1]['attenuation'], 0);
        expect(_Midi(current).attacks, 216);
        await edit(revise([off]));
        expect(_Midi(current).attacks, 28);
        await edit(
          revise([
            for (final id in [1, 2]) mix(id, {'solo': true}),
          ]),
        );
        expect(_Midi(current).attacks, 16);
        await edit(
          revise([
            {...off, 'enabled': true},
          ]),
        );
        expect(_Midi(current).attacks, 128);
        expect(music()['arrangement'], arr);
        expect(music()['layers'][0]['mute'], isTrue);
        await reject(
          revise([
            mix(1, {'volume': 101}),
          ]),
        );
      },
    );

    test(
      'M23–24 · LAVA 9 en ambos patrones, K1–4, ADSR, LFO y banco FX',
      () async {
        await start(bruma);
        final palette = info()['palette'] as List;
        expect(palette.singleWhere((p) => p['name'] == 'LAVA 9')['part'], 90);
        expect(palette.any((p) => p['part'] == 9), isFalse);
        final old = music();
        const controls = {
          'knobs': [0, 45, 75, 100],
          'adsr': [100, 42, 26, 0],
          'lfo': [5, 95, 85, 6],
        };
        await edit(revise([mix(1, controls)]));
        await edit(
          revise([
            mix(1, {'part': 90}),
          ]),
        );
        expect(music()['layers'], [
          {
            ...old['layers'][0],
            ...controls,
            'part': 90,
            'instrument': 'LAVA 9',
          },
          ...(old['layers'] as List).skip(1),
        ]);
        for (final key in ['steps', 'events']) {
          expect(music()[key], [
            for (final e in old[key])
              if (e['layer'] == 1) {...e, 'part': 90} else e,
          ]);
        }
        final bank = info()['fx_index'] as int;
        const fx = {
          'op': 'effects',
          'fx': [99, 7, 100, 0],
        };
        await edit(revise([fx]));
        expect(music()['instruments'], [
          for (final inst in old['instruments'])
            if (inst['index'] == bank) {...inst, 'fx': fx['fx']} else inst,
        ]);
        expect(current.midi, original.midi);
        for (final invalid in [
          mix(1, {'part': 9}),
          mix(1, {
            'lfo': [6, 50, 0, 0],
          }),
          mix(1, {
            'adsr': [101, 0, 0, 0],
          }),
          {
            ...fx,
            'fx': [0, 8, 0, 0],
          },
        ]) {
          await reject(revise([invalid]));
        }
      },
    );
  }, skip: bruma.isEmpty ? 'Falta FM1_BRUMA' : false);

  test(
    'Referencia privada · 329 → 337 ataques, timbre y doble deshacer',
    () async {
      await start('$reference/cancion.json');
      final cli = await File('$reference/proyecto.mid').readAsBytes();
      expect(sha256.convert(current.midi), sha256.convert(cli));
      final notes = info()['loop_notes'] as List;
      expect(notes.length, 56);
      expect(notes.where((n) => n['release'] != null).length, 46);
      expect(info()['duracion_segundos'], 40);
      expect(_Midi(current).attacks, 329);
      final ambiguous = notes.firstWhere((n) => n['release'] == null);
      await reject(
        revise([
          {
            'op': 'delete_note',
            'event': ambiguous['event'],
            'layer': ambiguous['layer'],
          },
        ]),
      );
      await edit(revise([note]));
      expect(_Midi(current).attacks, 337);
      final added = current;
      final part = music()['layers'][0]['part'] == 90 ? 1 : 90;
      await edit(
        revise([
          mix(1, {'part': part}),
        ]),
      );
      expect(music()['layers'][0]['part'], part);
      expect(_Midi(current).attacks, 337);
      history = await reopen();
      await history.undo();
      await reload(added);
      await history.undo();
      await reload(original);
      expect(sha256.convert(current.midi), sha256.convert(cli));
    },
    skip: reference.isEmpty ? 'Falta FM1_REFERENCE' : false,
  );
}
