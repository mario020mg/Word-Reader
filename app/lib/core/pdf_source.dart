// Getting words + their boxes out of PDF pages: from the PDF's text (exact
// character boxes from PDFium) or, for scans / broken fonts, with on-device OCR.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'layout.dart';

final _space = RegExp(r'\s');

/// Words of a page from its text layer, with boxes in page fractions.
Future<PageText> textLayerPage(PdfPage page) async {
  final t = await page.loadStructuredText(ensureLoaded: true);
  final w = page.width, h = page.height;
  final words = <PageWord>[];
  PageWord? cur;
  void finish(String brk) {
    if (cur != null) {
      cur!.brk = brk;
      words.add(cur!);
      cur = null;
    } else if (brk != ' ' && words.isNotEmpty && words.last.brk == ' ') {
      words.last.brk = brk;
    }
  }

  final text = t.fullText;
  final n = math.min(text.length, t.charRects.length);
  for (var i = 0; i < n; i++) {
    final c = text[i];
    final code = c.codeUnitAt(0);
    if (code < 0x20 && c != '\n' && c != '\r' && c != '\t') {
      // Invisible control chars. PDFium writes U+0002 where a word was hyphenated at
      // a line end ("compren\u0002sión"): drop it, the word continues on the next line.
      continue;
    }
    if (c == '\n' || c == '\r') {
      finish('\n');
    } else if (_space.hasMatch(c)) {
      finish(' ');
    } else {
      cur ??= PageWord('', [], ' ', <Rect?>[]);
      cur!.str += c;
      final pr = t.charRects[i];
      if (pr.isEmpty) {
        cur!.chars!.add(null);
        continue;
      }
      final fr = pr.toRect(page: page);
      final r = Rect.fromLTRB(
        fr.left / w,
        fr.top / h,
        fr.right / w,
        fr.bottom / h,
      );
      cur!.chars!.add(r);
      final rects = cur!.rects;
      if (rects.isNotEmpty &&
          (rects.last.center.dy - r.center.dy).abs() < r.height * 0.6) {
        rects[rects.length - 1] = rects.last.expandToInclude(r);
      } else {
        rects.add(r);
      }
    }
  }
  finish('\n');
  return layoutPage(words, page.pageNumber, h / w);
}

/// Text of a page from its text layer only (fast, for the garbled / scan check).
Future<String> plainPageText(PdfPage page) async {
  final t = await page.loadText();
  return t?.fullText ?? '';
}

/// On-device OCR (Android / iOS). Words with boxes from ML Kit.
class Ocr {
  Ocr(this.tmpDir);
  final Directory tmpDir;
  TextRecognizer? _rec;

  static bool get supported => Platform.isAndroid || Platform.isIOS;

  Future<PageText> page(PdfPage page) async {
    if (!supported) {
      throw UnsupportedError('OCR is only available on Android and iOS.');
    }
    _rec ??= TextRecognizer(script: TextRecognitionScript.latin);
    // ~2000 px wide: sharp enough for small print, fast enough per page.
    final scale = math.min(4.0, 2000 / page.width);
    final pw = (page.width * scale).roundToDouble(),
        ph = (page.height * scale).roundToDouble();
    final img = await page.render(
      fullWidth: pw,
      fullHeight: ph,
      backgroundColor: 0xffffffff,
    );
    if (img == null) {
      throw StateError('Could not draw page ${page.pageNumber}.');
    }
    final ui.Image image;
    try {
      image = await img.createImage();
    } finally {
      img.dispose();
    }
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final iw = image.width.toDouble(), ih = image.height.toDouble();
    image.dispose();
    final file = File('${tmpDir.path}/ocr_page.png');
    await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    final result = await _rec!.processImage(InputImage.fromFilePath(file.path));

    final words = <PageWord>[];
    void end(String brk) {
      if (words.isNotEmpty && (brk == '\n\n' || words.last.brk == ' ')) {
        words.last.brk = brk;
      }
    }

    for (final block in result.blocks) {
      for (final line in block.lines) {
        for (final el in line.elements) {
          final str = el.text.replaceAll(RegExp(r'\s+'), '');
          if (str.isEmpty) continue;
          final b = el.boundingBox;
          words.add(
            PageWord(str, [
              Rect.fromLTRB(
                b.left / iw,
                b.top / ih,
                b.right / iw,
                b.bottom / ih,
              ),
            ], ' '),
          );
        }
        end('\n');
      }
      end('\n\n');
    }
    return layoutPage(words, page.pageNumber, page.height / page.width);
  }

  void dispose() => _rec?.close();
}
