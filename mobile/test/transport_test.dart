import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/transport.dart';
import 'package:material_ui/material_ui.dart';

const info = {
  'delivery': {'engine': '0123456789abcdef', 'frames': 88201},
  'SONG': {
    'capas_por_parte': [[], [], []],
  },
};
const audio = MethodChannel('fm1/audio');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Transport t;
  late Completer<File> render;
  late List<MethodCall> calls;
  late bool focus;
  late int cancelled;

  Future<void> event(String name, int id, [int? frame]) async {
    await messenger.handlePlatformMessage(
      audio.name,
      audio.codec.encodeMethodCall(
        MethodCall(name, {'id': id, 'frame': frame}),
      ),
      (_) {},
    );
  }

  setUp(() {
    calls = [];
    cancelled = 0;
    focus = true;
    render = Completer<File>.sync();
    messenger.setMockMethodCallHandler(audio, (call) async {
      calls.add(call);
      if (call.method == 'stop') return 44000;
      return focus;
    });
    t = Transport(() => render.future, () => cancelled++)..bind('A', info);
  });
  tearDown(() {
    t.dispose();
    messenger.setMockMethodCallHandler(audio, null);
  });

  testWidgets('detener invalida el render y eventos tardíos', (tester) async {
    t.toggle();
    await tester.pump();
    final id = calls.single.arguments['id'];
    t.stop();
    render.complete(File('old.wav'));
    await tester.pump();
    await event('playing', id, 1000);
    expect(t.active, isFalse);
    expect(t.fraction, 0);
    expect(cancelled, 1);
    expect(calls.map((c) => c.method), ['arm', 'stop']);
  });

  testWidgets('interrupción al preparar y retorno sin arranque', (
    tester,
  ) async {
    t.toggle();
    await tester.pump();
    await event('interrupted', calls.first.arguments['id']);
    render.complete(File('old.wav'));
    t.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(t.active, isFalse);
    expect(cancelled, 1);
    expect(calls.last.method, 'stop');
  });

  testWidgets('posición nativa, pausa, seek y cambio de revisión', (
    tester,
  ) async {
    render = Completer<File>()..complete(File('a.wav'));
    t.seekPart(2);
    expect(t.part, 2);
    t.toggle();
    await tester.pump();
    expect(calls.last.arguments['start'], 29401);
    final id = calls.last.arguments['id'];
    await event('playing', id, 29401);
    await event('position', id, 42000);
    expect(t.fraction, 42000 / 88201);
    t.pause();
    await tester.pump();
    t.bind('A', info);
    expect(t.fraction, 44000 / 88201);
    t.toggle();
    await tester.pump();
    expect(calls.last.arguments['start'], 44000);
    await event('interrupted', id);
    expect(t.active, isTrue);
    await event('interrupted', calls.last.arguments['id'], 75000);
    expect(t.part, 3);
    expect(t.active, isFalse);
    t.bind('B', info);
    expect(t.fraction, 0);
  });

  Future<void> show(WidgetTester tester, {bool compact = false}) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(body: TransportBar(t, enabled: true, compact: compact)),
      ),
    );
  }

  testWidgets('320 al 200 %, intervalo validado y rangos por cuadros', (
    tester,
  ) async {
    render = Completer<File>()..complete(File('song.wav'));
    await show(tester);
    expect(find.bySemanticsLabel(RegExp('Posición')), findsOneWidget);
    await tester.tap(find.byTooltip('Repetir intervalo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '0,5');
    await tester.enterText(find.byType(TextFormField).last, '0,4');
    Future<void> apply() async {
      await tester.ensureVisible(find.text('Aplicar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
    }

    await apply();
    expect(find.text('Fin posterior al inicio'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, '1');
    await apply();
    await tester.tap(find.byTooltip('Reproducir'));
    await tester.pump();
    expect(calls.last.arguments, containsPair('loop', 22050));
    expect(calls.last.arguments, containsPair('end', 44100));
    expect(calls.last.arguments, containsPair('frames', 88201));
    t.bind('B', info);
    await tester.pump();
    expect(find.textContaining('Repetir '), findsNothing);
  });

  testWidgets('mini: salida sin foco y detener', (tester) async {
    focus = false;
    await show(tester, compact: true);
    await tester.tap(find.byTooltip('Reproducir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sin foco'), findsOneWidget);
    expect(calls.single.method, 'arm');
    await tester.tap(find.byTooltip('Detener'));
    await tester.pump();
    expect(find.text('Detenido'), findsOneWidget);
  });
}
