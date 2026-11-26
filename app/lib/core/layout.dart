// Word boxes on PDF pages and turning a page's words into reader text.
//
// A box is a rectangle in page fractions (0..1, origin top-left), so it is valid
// at any zoom. One [WordBox] per \S+ token of the text: words never contain
// whitespace, so the tokens of the text line up 1:1 with the boxes.
import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'text.dart';

class WordBox {
  WordBox(this.page, this.rects, [this.focus]);

  /// 1-based page number.
  final int page;

  /// One rect per line the word is on (two for a word hyphenated across lines).
  List<Rect> rects;

  /// Exact box of the focus (ORP) letter, when the PDF gives per-character
  /// boxes (text-layer PDFs). Null for OCR words: estimate it inside [rects].
  Rect? focus;

  /// [page, x0, y0, x1, y1, ...rects, [focus]] (the focus list is optional).
  List<Object> toJson() => [
    page.toDouble(),
    for (final r in rects) ...[r.left, r.top, r.right, r.bottom],
    if (focus != null) [focus!.left, focus!.top, focus!.right, focus!.bottom],
  ];

  static WordBox fromJson(List<dynamic> j) {
    Rect? focus;
    if (j.isNotEmpty && j.last is List) {
      final f = (j.last as List).map((v) => (v as num).toDouble()).toList();
      focus = Rect.fromLTRB(f[0], f[1], f[2], f[3]);
      j = j.sublist(0, j.length - 1);
    }
    final rects = <Rect>[];
    for (var i = 1; i + 3 < j.length; i += 4) {
      rects.add(
        Rect.fromLTRB(
          (j[i] as num).toDouble(),
          (j[i + 1] as num).toDouble(),
          (j[i + 2] as num).toDouble(),
          (j[i + 3] as num).toDouble(),
        ),
      );
    }
    return WordBox((j[0] as num).toInt(), rects, focus);
  }
}

/// A word found on a page, before it becomes text. [brk] is what follows it:
/// ' ', '\n' (line break) or '\n\n' (paragraph break).
class PageWord {
  PageWord(this.str, this.rects, this.brk, [this.chars]);
  String str;
  List<Rect> rects;
  String brk;
  bool eol = false;

  /// Box of each UTF-16 unit of [str] (null entries: no box), when known.
  List<Rect?>? chars;
}

/// Text of one page plus one box per token.
class PageText {
  PageText(this.text, this.boxes);
  final String text;
  final List<WordBox> boxes;
}

final _hyphenEnd = RegExp(r'\p{L}[-­‐‑¬]$', unicode: true);
final _lowerStart = RegExp(r'^\p{Ll}', unicode: true);

double _r4(double v) => (v * 1e4).roundToDouble() / 1e4;

/// Page words -> text + boxes. Lines are reflowed into paragraphs and words
/// hyphenated across a line break are joined ("exam-" + "ple" -> "example").
/// [aspect] = page height / width.
PageText layoutPage(List<PageWord> words, int page, double aspect) {
  for (final w in words) {
    w.eol = w.brk != ' ';
  }
  reflowLines(words, aspect);
  final merged = <PageWord>[];
  for (var i = 0; i < words.length; i++) {
    var w = words[i];
    while (w.eol &&
        i + 1 < words.length &&
        _hyphenEnd.hasMatch(w.str) &&
        _lowerStart.hasMatch(words[i + 1].str)) {
      final n = words[++i];
      final wc = w.chars, nc = n.chars;
      w = PageWord(
        w.str.substring(0, w.str.length - 1) + n.str,
        [...w.rects, ...n.rects],
        n.brk,
        wc != null && nc != null
            ? [...wc.sublist(0, wc.length - 1), ...nc]
            : null,
      )..eol = n.eol;
    }
    merged.add(w);
  }
  final sb = StringBuffer();
  final boxes = <WordBox>[];
  Rect r4(Rect r) =>
      Rect.fromLTRB(_r4(r.left), _r4(r.top), _r4(r.right), _r4(r.bottom));
  for (var k = 0; k < merged.length; k++) {
    final w = merged[k];
    sb.write(w.str);
    if (k < merged.length - 1) sb.write(w.brk);
    // The reader shows cleanWord(str); only map the letter when it's the same string.
    final chars = w.chars;
    Rect? focus;
    if (chars != null &&
        chars.length == w.str.length &&
        cleanWord(w.str) == w.str) {
      focus = chars[orpIndex(w.str)];
    }
    boxes.add(
      WordBox(page, [
        for (final r in w.rects) r4(r),
      ], focus == null ? null : r4(focus)),
    );
  }
  return PageText(sb.toString(), boxes);
}

class _Line {
  _Line(Rect r, this.first)
    : x0 = r.left,
      y0 = r.top,
      x1 = r.right,
      y1 = r.bottom;
  double x0, y0, x1, y1;
  final PageWord first;
  late PageWord last;
}

/// Decide, from geometry, which line breaks are real (in place, whitespace only).
/// A line that ended only because the next word didn't fit -> ' '. A bigger
/// vertical gap or a font-size change -> paragraph. Otherwise the break is kept.
void reflowLines(List<PageWord> words, double aspect) {
  final lines = <_Line>[];
  _Line? line;
  for (final w in words) {
    for (final r in w.rects) {
      line ??= _Line(r, w);
      line.x0 = math.min(line.x0, r.left);
      line.y0 = math.min(line.y0, r.top);
      line.x1 = math.max(line.x1, r.right);
      line.y1 = math.max(line.y1, r.bottom);
    }
    if (w.brk != ' ') {
      if (line != null) {
        line.last = w;
        lines.add(line);
      }
      line = null;
    }
  }
  final gaps = <double>[];
  for (var k = 0; k < lines.length - 1; k++) {
    final g = lines[k + 1].y0 - lines[k].y1;
    if (g >= 0) gaps.add(g);
  }
  gaps.sort();
  final lineGap = gaps.length >= 3 ? gaps[gaps.length ~/ 2] : null;

  for (var k = 0; k < lines.length - 1; k++) {
    final l = lines[k], n = lines[k + 1];
    if (l.last.brk == ' ') continue;
    final h = l.y1 - l.y0, hn = n.y1 - n.y0;
    if (!(h > 0) || !(hn > 0)) continue;
    var right = l.x1;
    for (final o in lines) {
      if ((o.x0 - l.x0).abs() < 0.03 && o.x1 > right) right = o.x1;
    }
    final r0 = n.first.rects.isEmpty ? null : n.first.rects.first;
    final nextWord = r0 == null ? 0.0 : r0.width;
    final space = 0.25 * h * aspect;
    final wrapped = l.x1 + space + nextWord > right - space;
    final newColumn = n.y0 < l.y0 - h * 0.5;
    final gap = n.y0 - l.y1;
    final bigGap = lineGap != null
        ? gap > lineGap * 1.5 + h * 0.15
        : gap > h * 0.7;
    final sizeChange = math.max(h, hn) / math.min(h, hn) > 1.4;
    if (sizeChange || (!newColumn && bigGap)) {
      l.last.brk = '\n\n';
    } else if (wrapped) {
      l.last.brk = ' ';
    } else {
      l.last.brk = newColumn ? '\n\n' : '\n';
    }
  }
}

/// Extra pause (multiplier, >= 1) for moving from word [a] to the next word [b]
/// on the page: a big jump means a table cell, another column or a heading, so
/// the eye needs a moment. [aspect] = page height / width. Normal spaces and
/// ordinary line wraps return 1.
double gapPause(WordBox a, WordBox b, double aspect) {
  if (a.rects.isEmpty || b.rects.isEmpty || a.page != b.page) return 1;
  final ra = a.rects.last, rb = b.rects.first;
  final h = ra.height;
  if (!(h > 0) || !(aspect > 0)) return 1;
  // Horizontal distances in "line heights" (x fractions -> same units as y).
  double lines(double dx) => dx / (h * aspect);
  final sameLine = (ra.center.dy - rb.center.dy).abs() < h * 0.5;
  if (sameLine) {
    if (rb.left < ra.left) return 2.0; // goes back left on the same line
    final gap = lines(rb.left - ra.right);
    if (gap > 3) return 2.2; // far: another table column
    if (gap > 1.2) return 1.8; // wider than any normal space: next cell
    return 1;
  }
  if (rb.bottom < ra.top) return 2.0; // jumps up: next column / other cell
  final vgap = (rb.top - ra.bottom) / h; // in line heights
  if (vgap > 1.0) return 1.5; // extra space between rows / blocks
  // Next line starts right of where a normal line would (indented cell, other column).
  if (lines(rb.left - ra.left) > 2 && rb.left > ra.right) return 1.8;
  return 1;
}

final _bigSpace = RegExp(r'\t| {3,}');

/// Same idea for plain text: a tab or 3+ spaces between words (copied tables).
double textGapPause(String between) => _bigSpace.hasMatch(between) ? 1.8 : 1;
