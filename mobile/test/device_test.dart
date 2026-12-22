import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/device.dart';
import 'package:fm1_mobile/device_link.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Lectura sólo para G1 USB v1 de mapas 2 a 4', () {
    final info = {
      'firmware': 'G1',
      'flash_read': true,
      'protocol': 1,
      'size': 1048576,
      'page_size': 256,
    };
    for (final map in [1, 2, 3, 4, 5]) {
      expect(supportsG1Capture({...info, 'map': map}), map >= 2 && map <= 4);
    }
    expect(
      supportsG1Capture({...info, 'map': 2, 'firmware': 'other'}),
      isFalse,
    );
    expect(
      supportsG1Capture({...info, 'map': 2, 'flash_read': false}),
      isFalse,
    );
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pair = (id: 42, input: 1, output: 2);
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(midiChannel, (call) async {
      calls.add(call.method);
      if (call.method == 'close') return 0;
      throw PlatformException(code: 'permission');
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(midiChannel, null));
  testWidgets('Linux: guía sin acceso a MIDI', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceView(
            root: Directory.current,
            captured: (_, _) => fail('capture'),
            onBusy: (_) => fail('busy'),
          ),
        ),
      ),
    );
    expect(find.textContaining('USB no disponible'), findsOneWidget);
    expect(find.text('Primera copia'), findsOneWidget);
    expect(calls, isEmpty);
  });
  test('Acceso denegado cierra; versión pública no abre siquiera', () async {
    final run = DeviceLink(pair)
        .run(null, (_, _) {}, fake: (_, _) => fail('FFI'));
    await expectLater(
      run,
      throwsA(g1Lab ? isA<PlatformException>() : isA<UnsupportedError>()),
    );
    expect(calls, g1Lab ? ['open', 'close'] : []);
  });
  if (g1Lab) {
    test('Retirada invalida trabajo y cierra puertos', () async {
      messenger.setMockMethodCallHandler(midiChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'open') return null;
        if (call.method == 'close') return 0;
        throw PlatformException(code: 'disconnect');
      });
      final run = DeviceLink(pair).run(
        null,
        (_, _) {},
        fake: (id, data) {
          if (id == 0) return {'id': 9};
          expect(id, 9);
          if (data.isNotEmpty) {
            expect(data, [3]);
            calls.add('drop');
            return {};
          }
          return {
            'tx': [240, 247],
            'abort': [],
            'ms': 10,
          };
        },
      );
      await expectLater(run, throwsA(isA<PlatformException>()));
      expect(calls, ['open', 'exchange', 'drop', 'close']);
    });
  }
}
