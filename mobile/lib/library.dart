import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'abi.dart';

class Library {
  final Directory root;
  final Abi abi;
  Library(this.root, this.abi);

  Future<String> fingerprint(File file) async {
    if (await file.length() > 4 * 1024 * 1024) throw AbiError(-4);
    return (await sha256.bind(file.openRead()).single).toString();
  }

  static Future<Library> open() async {
    final support = await getApplicationSupportDirectory();
    return Library(
      await Directory('${support.path}/fm1').create(recursive: true),
      Abi(),
    );
  }

  Future<List<File>> entries() async {
    final files = <File>[];
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory || !dir.path.split('/').last.startsWith('take-')) {
        continue;
      }
      await for (final file in dir.list(followLinks: false)) {
        if (file is File && !file.path.endsWith('.partial')) files.add(file);
      }
    }
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  Future<File?> pick() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return null;
    final file = files.single;
    final ext = file.extension?.toLowerCase();
    if (!['json', 'zip', 'bin'].contains(ext)) throw AbiError(-4);
    final dir = await root.createTemp(
      'take-${DateTime.now().millisecondsSinceEpoch}-',
    );
    final temp = File('${dir.path}/data.partial');
    try {
      final sink = temp.openWrite();
      var total = 0;
      try {
        await for (final bytes in file.readAsByteStream()) {
          total += bytes.length;
          if (total > 4 * 1024 * 1024) throw AbiError(-4);
          sink.add(bytes);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      final name = file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      return await temp.rename(
        '${dir.path}/${name.substring(0, name.lastIndexOf('.'))}.$ext',
      );
    } catch (_) {
      await dir.delete(recursive: true);
      rethrow;
    }
  }

  Future<bool> export(Song song, bool midi) async {
    final bytes = midi ? song.midi : song.project;
    final dir = await root.createTemp('export-');
    try {
      final name = midi ? 'cancion.mid' : 'proyecto.json';
      final copy = await File('${dir.path}/$name')
          .writeAsBytes(bytes, flush: true);
      return await FilePicker.saveFile(
            fileName: name,
            bytes: await copy.readAsBytes(),
            mimeType: midi ? 'audio/midi' : 'application/json',
          ) !=
          null;
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
