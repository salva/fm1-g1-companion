import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_mobile/session.dart';

void main() {
  test('uncertain A survives selection of B until acknowledged', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final other = File('${dir.path}/other.json');
    final a = Session(dir)..remember(Stage.wav, 'A · r2');
    a.save(Stage.wav);
    final restored = Session(dir)..restore([]);
    restored.save(Stage.idle, selected: other, hash: '0' * 64);
    final b = Session(dir);
    expect(b.restore([other]), same(other));
    expect(b.warning, contains('A · r2'));
    b.acknowledge();
    expect((Session(dir)..restore([other])).warning, isEmpty);
  });
}
