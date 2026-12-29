import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/reader.dart';
import '../core/text.dart';
import 'theme.dart';

/// One word, split before / focus / after. The two sides take equal space, so the
/// focus letter's centre is always the centre of the box (ORP alignment).
///
/// With the "phrase" option, the words before and after the current one (same
/// paragraph) are shown dimmed on the same line, so the phrase slides left one
/// word at a time and you can glance at the context without moving your eyes.
class WordDisplay extends StatelessWidget {
  const WordDisplay({super.key, required this.reader, required this.fontSize});
  final ReaderController reader;
  final double fontSize;

  /// Context words colour: readable at a glance, clearly behind the current word.
  static const contextColor = Color(0xff5f6574);

  static double _width(String s, TextStyle style) {
    if (s.isEmpty) return 0;
    final tp = TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return tp.width;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        return ListenableBuilder(
          // index: next word; part: second half of a long word
          listenable: Listenable.merge([reader.index, reader.part]),
          builder: (context, _) {
            final word = reader.displayWord;
            if (word.isEmpty) return const SizedBox.shrink();
            final k = orpIndex(word);
            final before = word.substring(0, k),
                focus = word.substring(k, k + 1),
                after = word.substring(k + 1);
            // Shrink the font if a long word would overflow (the focus letter stays centred).
            var size = fontSize;
            final base = TextStyle(fontSize: size, color: C.text, height: 1.1);
            final avail = c.maxWidth - 24;
            final focusStyle = base.copyWith(fontWeight: FontWeight.w700);
            final needed =
                2 * math.max(_width(before, base), _width(after, base)) +
                _width(focus, focusStyle);
            if (needed > avail && avail > 0) {
              size = math.max(10, (size * avail / needed).floorToDouble());
            }
            final style = base.copyWith(fontSize: size);
            final dim = style.copyWith(color: contextColor);

            // ---- phrase context (same paragraph only)
            var left = '', right = '';
            if (reader.opt('phrase')) {
              final words = reader.words, para = reader.wordPara;
              final i = reader.index.value.clamp(0, words.length - 1);
              final side =
                  (avail -
                      _width(
                        focus,
                        style.copyWith(fontWeight: FontWeight.w700),
                      )) /
                  2;
              // Left: previous words until the side is full; the oldest one is
              // cut at the box edge (the line is anchored at the current word).
              final room = side - _width(before, style);
              for (var j = i - 1; j >= 0 && para[j] == para[i]; j--) {
                left = '${words[j]} $left';
                if (_width(left, dim) > room) break;
              }
              // Right: the next words (cut at the box edge). Not while the first
              // half of a long word is shown, its second half comes next.
              final splitFirst = reader.isSplit(i) && reader.part.value == 0;
              if (!splitFirst) {
                final from = i + (reader.pairs(i) ? 2 : 1);
                final next = <String>[];
                for (
                  var j = from;
                  j < words.length && para[j] == para[i] && next.length < 12;
                  j++
                ) {
                  next.add(words[j]);
                }
                if (next.isNotEmpty) right = ' ${next.join(' ')}';
              }
            }

            // Each side is laid out at its natural width, anchored at the focus
            // letter, and cut at the box edge: the left side grows leftwards.
            Widget sideText(List<TextSpan> spans, TextAlign a) => Expanded(
              child: ClipRect(
                child: OverflowBox(
                  alignment: a == TextAlign.right
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  minWidth: 0,
                  maxWidth: double.infinity,
                  child: Text.rich(
                    TextSpan(children: spans),
                    maxLines: 1,
                    softWrap: false,
                    style: style,
                  ),
                ),
              ),
            );
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  sideText([
                    TextSpan(text: left, style: dim),
                    TextSpan(text: before),
                  ], TextAlign.right),
                  Text(
                    focus,
                    style: style.copyWith(
                      color: C.focus,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  sideText([
                    TextSpan(text: after),
                    TextSpan(text: right, style: dim),
                  ], TextAlign.left),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
