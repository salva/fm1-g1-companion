import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/abi.dart';
import 'package:fm1_mobile/delivery.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fm1/delivery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Sólo ZIP sale por guardado privado; no se envían bytes ni se borran', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'Verificado por relectura';
    });
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    for (final ext in ['zip', 'bin']) {
      calls.clear();
      final file = await File('${dir.path}/test.$ext')
          .writeAsString('original');
      for (final backup in [true, false]) {
        await deliverFile(file, share: true, privateBackup: backup);
      }
      await deliverFile(file, share: false, privateBackup: false);
      expect(calls, isEmpty);
      if (ext == 'bin') {
        await deliverFile(file, share: false, privateBackup: true);
        expect(calls, isEmpty);
        continue;
      }
      expect(
        await deliverFile(file, share: false, privateBackup: true),
        contains('Verificado'),
      );
      expect(calls.single.arguments, {
        'path': file.path,
        'share': false,
        'privateBackup': true,
      });
      expect(await file.readAsString(), 'original');
    }
  });

  Future<String?>? result;
  Future<void> open(WidgetTester tester, {bool midi = true}) async {
    final song = Song(
      {
        'can_share_project': true,
        'tracks': 2,
        'attacks': 1,
        'song': {
          'modo': 'LOOP',
          'duracion_segundos': 0.5,
          'SONG': {'activo': false},
          'delivery': {
            'engine': 'v3',
            'pcm_bytes': 132300,
            'wav_supported': true,
          },
        },
      },
      Uint8List(20),
      Uint8List(midi ? 71 : 0),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  result = chooseDelivery(context, song, 'Bruma · r1'),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final item = find.text(label);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'sin validación nativa no admite JSON; elegir WAV actualiza el adjunto',
    (tester) async {
      await open(tester);
      expect(find.textContaining('0,50 s'), findsOneWidget);
      expect(find.textContaining('JSON bloqueado'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Proyecto editable'),
            )
            .onSelected,
        isNull,
      );
      expect(find.textContaining('2 pistas'), findsOneWidget);
      await tap(tester, 'WAV');
      expect(find.textContaining('132300 bytes'), findsOneWidget);
      await tap(tester, 'Compartir WAV…');
      expect(await result, 'share:wav');
    },
  );

  testWidgets('guardar es distinto de compartir', (tester) async {
    await open(tester);
    await tap(tester, 'Guardar MIDI…');
    expect(await result, 'mid');
  });

  testWidgets('sin MIDI se puede revisar WAV y cancelar en pantalla estrecha', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, midi: false);
    expect(find.text('Guardar WAV…'), findsOneWidget);
    expect(find.text('Guardar MIDI…'), findsNothing);
    await tap(tester, 'Cancelar');
    expect(await result, isNull);
  });
}
