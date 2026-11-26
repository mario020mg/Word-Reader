import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/reader.dart';
import '../core/text.dart';
import 'theme.dart';

/// One word, split before / focus / after. The two sides take equal space, so the
/// focus letter's centre is always the centre of the box (ORP alignment).
class WordDisplay extends StatelessWidget {
  const WordDisplay({super.key, required this.reader, required this.fontSize});
  final ReaderController reader;
  final double fontSize;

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
            final needed =
                2 * math.max(_width(before, base), _width(after, base)) +
                _width(focus, base.copyWith(fontWeight: FontWeight.w700));
            if (needed > avail && avail > 0) {
              size = math.max(10, (size * avail / needed).floorToDouble());
            }
            final style = base.copyWith(fontSize: size);
            Widget side(String s, TextAlign a) => Expanded(
              child: Text(
                s,
                textAlign: a,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: style,
              ),
            );
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  side(before, TextAlign.right),
                  Text(
                    focus,
                    style: style.copyWith(
                      color: C.focus,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  side(after, TextAlign.left),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
