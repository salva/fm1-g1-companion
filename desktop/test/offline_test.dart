import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:g1_companion/delivery.dart';
import 'package:g1_companion/session.dart';

void main() {
  final demo = Platform.environment['G1_TEST_PROJECT'];
  final exe = Platform.environment['G1_TEST_CLI'];
  test(
    'real CLI: preserve source, branch, reopen, export and detect truncation',
    () async {
      final dir = await Directory.systemTemp.createTemp('g1-e2e-');
      addTearDown(() => dir.delete(recursive: true));
      Future<String> invoke(List<String> args) async {
        final result = await Process.run(exe!, args);
        expect(result.exitCode, 0, reason: result.stderr);
        return result.stdout;
      }

      final source = await Session.fingerprint(demo!);
      final s = Session(demo, dir, invoke: invoke);
      await s.append('save', demo, []);
      expect(
        jsonDecode(await File(s.path).readAsString())['g1']['profile'],
        'G1W1',
      );
      expect(s.info['delivery']['midi']['attacks'], 329);
      await s.edit('sequence', ['--tempo', '125']);
      await s.jump(0);
      await s.revise({'op': 'duplicate', 'section': 1});
      expect(s.info['music']['arrangement']['parts'], hasLength(11));
      final recovered = await Session.readDirectory(dir, invoke: invoke);
      await recovered.jump(0);
      expect(recovered.children, [1, 2]);
      await recovered.jump(1);
      expect(recovered.info['bpm'], 125);
      for (final ext in ['wav', 'mid']) {
        final file = File('${dir.path}/test.$ext');
        await invoke(['export', recovered.path, file.path]);
        await verifyDelivery(file, recovered.info['delivery'], ext == 'wav');
        final stream = await file.open(mode: FileMode.append);
        await stream.truncate(await stream.length() - 1);
        await stream.close();
        await expectLater(
          verifyDelivery(file, recovered.info['delivery'], ext == 'wav'),
          throwsFormatException,
        );
      }
      expect(await Session.fingerprint(demo), source);
    },
    skip: demo == null || exe == null
        ? 'Set G1_TEST_CLI and G1_TEST_PROJECT to run against the private reference'
        : false,
  );
}
