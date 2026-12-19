import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/capture.dart';

void main() {
  for (final failure in ['dump', 'verify', 'project', 'editor-info', null]) {
    test(
      'capture stops at ${failure ?? "success"} and preserves verified ZIP',
      () async {
        final task = CaptureJob('take', true);
        final calls = <String>[];
        Future<String> invoke(List<String> args) async {
          calls.add(args.first);
          if (args.first == failure) throw Exception('interrupted');
          return '{}';
        }

        await task.execute(
          download: () async {
            await invoke(['dump']);
          },
          refresh: () {},
          invoke: invoke,
        );
        const order = ['dump', 'verify', 'project', 'editor-info'];
        expect(
          calls,
          order.take(failure == null ? 4 : order.indexOf(failure) + 1),
        );
        expect(task.verified, failure != 'dump' && failure != 'verify');
        expect(task.ready, failure == null);
        expect(task.failure == null, failure == null);
      },
    );
  }
  for (final project in [false, true]) {
    test(project ? 'omit project while verifying' : 'backup only', () async {
      final task = CaptureJob('take', project);
      final calls = <List<String>>[];
      await task.execute(
        download: () async {},
        refresh: () {},
        invoke: (args) async {
          calls.add(args);
          if (project) task.omitProject = true;
          return '{}';
        },
      );
      expect(calls, [
        ['verify', 'take.zip'],
      ]);
      expect(task.verified, isTrue);
      expect(task.ready, isFalse);
    });
  }
}
