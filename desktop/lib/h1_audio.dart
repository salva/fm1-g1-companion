import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const sampleRate = 44100;
const _stride = 6; // stereo, packed 24-bit PCM

// Hound writes WAVE_FORMAT_EXTENSIBLE for 24-bit audio. Feeding aplay the
// RIFF file directly can fail even when the device supports the PCM.
Future<int> pcmOffset(RandomAccessFile file, int frames) async {
  const invalid = FormatException('WAV H1 incompatible o incompleto');
  final bytes = await file.read(68);
  if (bytes.length < 44) throw invalid;
  final view = ByteData.sublistView(bytes);
  int word(int i) => view.getUint16(i, Endian.little);
  int dword(int i) => view.getUint32(i, Endian.little);
  String tag(int i) => String.fromCharCodes(bytes, i, i + 4);
  final header = 20 + dword(16);
  if (tag(0) != 'RIFF' ||
      tag(8) != 'WAVE' ||
      tag(12) != 'fmt ' ||
      word(22) != 2 ||
      dword(24) != sampleRate ||
      word(32) != _stride ||
      word(34) != 24 ||
      header + 8 > bytes.length ||
      !(header == 36 && word(20) == 1 ||
          header == 60 &&
              word(20) == 0xfffe &&
              word(36) == 22 &&
              word(38) == 24 &&
              dword(44) == 1 &&
              dword(48) == 0x00100000 &&
              dword(52) == 0xaa000080 &&
              dword(56) == 0x719b3800) ||
      tag(header) != 'data' ||
      dword(header + 4) != frames * _stride ||
      dword(4) != header + frames * _stride ||
      await file.length() != header + 8 + frames * _stride) {
    throw invalid;
  }
  return header + 8;
}

class H1Audio {
  H1Audio(this.path, this.frames, this.command);
  final String path;
  final int frames;
  final Future<String> Function(List<String>) command;
  Directory? _dir;
  Future<void>? _cleaning;
  bool _disposed = false;
  late final Future<(File, int)> rendered = _render();

  Future<(File, int)> _render() async {
    final dir = _dir = await Directory.systemTemp.createTemp('fm1-audio-');
    final wav = File('${dir.path}/mix.wav');
    try {
      if (_disposed) throw StateError('Cancelado');
      await command(['export', path, wav.path]);
      final file = await wav.open();
      try {
        return (wav, await pcmOffset(file, frames));
      } finally {
        await file.close();
      }
    } finally {
      if (_disposed) await (_cleaning ??= _clean());
    }
  }

  Future<void> _clean() async {
    final dir = _dir;
    _dir = null;
    try {
      await dir?.delete(recursive: true);
    } on FileSystemException catch (error) {
      stderr.writeln('No se pudo retirar el WAV temporal: $error');
    }
  }

  void dispose() {
    _disposed = true;
    if (_dir != null) unawaited(_cleaning ??= _clean());
  }
}

Future<Process> startPlayer({String device = 'default'}) =>
    Process.start('aplay', [
      '-q',
      '-D',
      'plug:$device',
      '-t',
      'raw',
      '-f',
      'S24_3LE',
      '-c',
      '2',
      '-r',
      '$sampleRate',
      '--buffer-time=80000',
    ]);

// One process per uninterrupted playback, including all loop iterations.
// No audio is sent until the caller has had a chance to cancel startup.
class Playback {
  Playback(this.start, this.end, this.loop, this.open);
  final int start, end;
  final int? loop;
  final Future<Process> Function() open;
  Process? _player;
  bool _cancelled = false;
  final _clock = Stopwatch();
  int _sent = 0;

  // Monotonic estimate, capped at submitted frames; not a DAC timestamp.
  int get position {
    final elapsed = _clock.elapsedMicroseconds * sampleRate ~/ 1000000;
    final frame = start + min<int>(_sent, elapsed);
    final from = loop;
    if (frame < end || from == null) return frame;
    return from + (frame - end) % (end - from);
  }

  void cancel() {
    _cancelled = true;
    _player?.kill(ProcessSignal.sigkill);
  }

  Future<void> play(File wav, int offset, void Function() started) async {
    final file = await wav.open();
    try {
      if (_cancelled) return;
      final process = _player = await open();
      final errors = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(process.stdout.drain<void>());
      // Broken pipes are normal on stop and on ALSA setup failure.
      process.stdin.done.ignore();
      if (_cancelled) {
        cancel();
        process.stdin.close().ignore();
        await process.exitCode;
        await errors;
        _player = null;
        return;
      }
      try {
        var cursor = start;
        await file.setPosition(offset + cursor * _stride);
        while (!_cancelled) {
          final count = min(end - cursor, sampleRate ~/ 40);
          final bytes = await file.read(count * _stride);
          if (_cancelled) break;
          if (bytes.length != count * _stride) {
            throw const FormatException('Lectura PCM incompleta');
          }
          process.stdin.add(bytes);
          await process.stdin.flush();
          if (_cancelled) break;
          _sent += count;
          if (!_clock.isRunning) {
            _clock.start();
            started();
          }
          cursor += count;
          if (cursor == end) {
            if (loop == null) break;
            cursor = loop!;
            await file.setPosition(offset + cursor * _stride);
          }
        }
        await process.stdin.close();
      } on IOException {
        if (!_cancelled &&
            await process.exitCode.timeout(
                  const Duration(milliseconds: 300),
                  onTimeout: () => 0,
                ) ==
                0) {
          rethrow;
        }
      }
      final status = await process.exitCode;
      _player = null;
      final text = (await errors).trim();
      if (!_cancelled && status != 0) {
        throw Exception(text.isEmpty ? 'aplay ($status)' : text);
      }
    } finally {
      _player?.kill(ProcessSignal.sigkill);
      _player = null;
      await file.close();
    }
  }
}
