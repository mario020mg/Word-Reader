// Persistence: small settings in SharedPreferences, the text / PDF / word boxes
// as files in the app's documents folder.
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'layout.dart';

class SavedLayout {
  SavedLayout({
    required this.pdfPath,
    required this.sizes,
    required this.textLayer,
    required this.total,
    required this.done,
    required this.boxes,
  });
  final String pdfPath;
  final List<List<double>> sizes; // [w, h] per page
  final bool textLayer;
  final int total, done;
  final List<WordBox> boxes;
}

class Store {
  late final Directory dir;
  late final SharedPreferences prefs;

  /// [baseDir] overrides where files go (tests); by default the app's private data folder.
  Future<void> init({Directory? baseDir}) async {
    final base = baseDir ?? await getApplicationSupportDirectory();
    dir = Directory('${base.path}/word_reader');
    await dir.create(recursive: true);
    prefs = await SharedPreferences.getInstance();
  }

  File get _textFile => File('${dir.path}/text.txt');
  File get _layoutFile => File('${dir.path}/layout.json');

  Directory get tmpDir => Directory.systemTemp;

  /// A fresh path for an imported PDF (unique, so an open viewer never sees it change).
  String newPdfPath() =>
      '${dir.path}/doc_${DateTime.now().millisecondsSinceEpoch}.pdf';

  Future<String?> loadText() async =>
      await _textFile.exists() ? _textFile.readAsString() : null;

  Future<void> saveText(String text) =>
      _textFile.writeAsString(text, flush: true);

  /// Text signature so saved boxes are only reused for the exact same text.
  static String sig(String t) =>
      '${t.length}:${t.substring(0, t.length < 64 ? t.length : 64)}:${t.substring(t.length < 64 ? 0 : t.length - 64)}';

  Future<void> saveLayout(String text, SavedLayout l) async {
    final json = jsonEncode({
      'sig': sig(text),
      'pdf': l.pdfPath,
      'sizes': l.sizes,
      'textLayer': l.textLayer,
      'total': l.total,
      'done': l.done,
      'boxes': [for (final b in l.boxes) b.toJson()],
    });
    final tmp = File('${_layoutFile.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(_layoutFile.path);
  }

  Future<SavedLayout?> loadLayout(String text) async {
    try {
      if (!await _layoutFile.exists()) return null;
      final j =
          jsonDecode(await _layoutFile.readAsString()) as Map<String, dynamic>;
      if (j['sig'] != sig(text)) return null;
      final pdf = j['pdf'] as String;
      if (!await File(pdf).exists()) return null;
      return SavedLayout(
        pdfPath: pdf,
        sizes: [
          for (final s in j['sizes'] as List)
            [for (final v in s as List) (v as num).toDouble()],
        ],
        textLayer: j['textLayer'] as bool,
        total: j['total'] as int,
        done: j['done'] as int,
        boxes: [
          for (final b in j['boxes'] as List) WordBox.fromJson(b as List),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// Forget the PDF: its boxes and every imported PDF file except [keep].
  Future<void> clearPdf({String? keep}) async {
    try {
      if (await _layoutFile.exists()) await _layoutFile.delete();
      await for (final f in dir.list()) {
        if (f is File && f.path.endsWith('.pdf') && f.path != keep) {
          await f.delete();
        }
      }
    } catch (_) {
      /* best effort */
    }
  }
}
