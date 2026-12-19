import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/capture.dart';

const id = 'job-123456789012345678901234';
String event(int seq, String kind, [Map<String, dynamic> data = const {}]) =>
    '${jsonEncode({'v': 1, 'job': id, 'seq': seq, 'kind': kind, 'data': data})}\n';

void main() {
  final read =
      event(1, 'stage', {'name': 'reading'}) +
      event(2, 'progress', {'bytes': 1048576});
  final zip = read + event(3, 'artifact', {'role': 'zip', 'sha256': 'a' * 64});
  final done = zip + event(4, 'done');

  test('fragmented stream: byte count alone never confirms publication', () {
    final events = CaptureEvents();
    for (final byte in utf8.encode(read)) {
      events.feed([byte], id);
    }
    expect(events.bytes, 1048576);
    expect(events.complete(0), isFalse);
    events.feed(utf8.encode(done.substring(read.length)), id);
    expect(events.complete(0), isTrue);
    expect(events.complete(1), isFalse);
  });

  test('invalid envelopes, gaps, unbounded payload, wrong terminal', () {
    for (final invalid in [
      done.replaceFirst('"v":1', '"v":2'),
      done.replaceFirst(id, 'other'),
      done.replaceFirst('"seq":2', '"seq":5'),
      done + event(5, 'error'),
      done.replaceFirst('1048576', '1048577'),
      done.trim(),
      'a' * 5000,
      read + event(3, 'done'),
      event(1, 'cancelled'),
    ]) {
      final events = CaptureEvents()..feed(utf8.encode(invalid), id);
      expect(events.complete(0), isFalse);
    }
  });

  for (final status in [
    'verified',
    'pending',
    'missing',
    'uncertain',
    'running',
  ]) {
    test('lost terminal: reconcile $status without another download', () async {
      final job = CaptureJob('/music/a b', true);
      final calls = <String>[];
      await job.start(
        'FM 1',
        {'firmware': 'G1'},
        refresh: () {},
        invoke: (args) async {
          calls.add(args.first);
          if (args.first == 'capture') {
            expect(args, contains('--prepare'));
            return jsonEncode({'v': 1, 'job': id});
          }
          expect(args, ['info', '--recover', id]);
          return jsonEncode({
            'v': 1,
            'job': id,
            'stage': status == 'running' ? 'running' : 'checking',
            'zip': {'path': job.zip, 'status': status},
            'project': {'path': '/other.json', 'status': 'verified'},
          });
        },
        spawn: (args) {
          calls.add('spawn');
          expect(args, [
            'capture',
            job.zip,
            job.json,
            '--port=FM 1',
            '--job',
            id,
          ]);
          return Process.start('/usr/bin/printf', ['%s', zip]);
        },
      );
      expect(calls, ['capture', 'spawn', 'info']);
      expect(job.verified, status == 'verified');
      expect(job.ready, isFalse);
      expect(job.failure, isNotNull);
    });
  }

  test(
    'backup only and child launch failure still invalidates late starts',
    () async {
      final job = CaptureJob('/music/a', false);
      final calls = <String>[];
      await job.start(
        'port',
        {},
        refresh: () {},
        invoke: (args) async {
          calls.add(args.first);
          expect(args, isNot(contains(job.json)));
          return jsonEncode({'v': 1, 'job': id, 'stage': 'invalidated'});
        },
        spawn: (_) async => throw const ProcessException('cli', []),
      );
      expect(calls, ['dump', 'info']);
      expect(job.verified, isFalse);
      expect(job.failure, isNotNull);
    },
  );
}
