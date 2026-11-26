import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:word_reader/core/layout.dart';
import 'package:word_reader/core/text.dart';

PageWord w(
  String s,
  double x0,
  double y0,
  double x1,
  double y1, [
  String brk = ' ',
]) => PageWord(s, [Rect.fromLTRB(x0, y0, x1, y1)], brk);

void main() {
  group('text', () {
    test('tokenize ignores empty tokens', () {
      expect(tokenize('  hola   mundo \n\n y '), ['hola', 'mundo', 'y']);
      expect(tokenize('   '), isEmpty);
    });

    test('junk: repeated chars and repeated words', () {
      final t = parseText('Hola ........ mundo ja ja ja ja fin');
      expect(t.where((x) => x.kept).map((x) => x.word), [
        'Hola',
        'mundo',
        'fin',
      ]);
      expect(cleanWord('a____b'), 'ab');
      // Three repeats are fine.
      expect(parseText('ja ja ja').where((x) => x.kept).length, 3);
    });

    test('orpIndex ~35% of the letters, ignoring punctuation', () {
      expect(orpIndex('a'), 0);
      expect(orpIndex('hola'), 1);
      expect(orpIndex('astillero,'), 3);
      expect(orpIndex('(hello,'), 2);
      expect(orpIndex('...'), 1);
    });

    test('delayMultiplier', () {
      expect(delayMultiplier('fin.'), 2.2);
      expect(delayMultiplier('¿qué?»'), 2.2);
      expect(delayMultiplier('coma,'), 1.5);
      expect(delayMultiplier('palabra'), 1);
    });

    test('lengthFactor: short words faster, long slower, average ~1', () {
      expect(letterCount('¿qué?'), 3);
      expect(lengthFactor(2, 5), lessThan(1));
      expect(lengthFactor(12, 5), greaterThan(1.3));
      expect(lengthFactor(40, 5), 1.8); // capped
      // Over a realistic Spanish sentence the average stays ~1.
      final ws = tokenize(
        'En un lugar de la Mancha, de cuyo nombre no quiero acordarme, no ha mucho tiempo que vivía un hidalgo de los de lanza en astillero',
      );
      final avg = ws.map(letterCount).reduce((a, b) => a + b) / ws.length;
      final mean =
          ws
              .map((w) => lengthFactor(letterCount(w), avg))
              .reduce((a, b) => a + b) /
          ws.length;
      expect(mean, closeTo(1, 0.08));
    });

    test('wordDifficulty: common faster, rare / numbers / names slower', () {
      double d(String w, [bool start = false]) =>
          wordDifficulty(w, sentenceStart: start);
      expect(d('de'), lessThan(d('hidalgo')));
      // Punctuation doesn't add letters.
      expect(d('hidalgo,'), closeTo(d('hidalgo'), 1e-9));
      expect(
        d('astillero'),
        greaterThan(d('cualquier')),
      ); // rare vs common, same length
      expect(d('1.234,56'), greaterThan(d('casa')));
      expect(d('24117RN76E'), greaterThan(d('1.234,56'))); // code > number
      expect(d('Quijano'), greaterThan(d('quijano'))); // name mid-sentence
      expect(
        d('Quijano', true),
        d('quijano', true),
      ); // sentence start: not a name
    });

    test('canPair: two tiny words, the first one common, no punctuation', () {
      expect(canPair('de', 'la'), isTrue);
      expect(canPair('in', 'the'), isTrue);
      expect(canPair('de,', 'la'), isFalse);
      expect(canPair('de', 'lanza'), isFalse);
      expect(canPair('xq', 'la'), isFalse);
    });

    test('splitPoint: near the middle, at a syllable break', () {
      const w = 'incomprensibilidades';
      final k = splitPoint(w);
      expect(k, inInclusiveRange(7, 13));
      const vowels = 'aeiouáéíóú';
      expect(
        vowels.contains(w[k - 1]),
        isTrue,
      ); // ...vowel | consonant+vowel...
      expect(vowels.contains(w[k]), isFalse);
      expect(splitPoint('extraordinariamente'), inInclusiveRange(6, 13));
    });

    test('looksGarbled', () {
      final garbage = List.filled(40, r'! " # $ a %').join(' ');
      expect(looksGarbled(garbage), isTrue);
      final ok = List.filled(
        10,
        'En un lugar de la Mancha, de cuyo nombre no quiero acordarme',
      ).join(' ');
      expect(looksGarbled(ok), isFalse);
    });
  });

  group('layout', () {
    test('hyphenated words are joined with both boxes', () {
      final words = [
        w('La', 0.1, 0.10, 0.15, 0.12),
        w('compren-', 0.16, 0.10, 0.30, 0.12, '\n'),
        w('sión', 0.1, 0.13, 0.17, 0.15, '\n'),
      ];
      final p = layoutPage(words, 1, 1.4);
      expect(p.text.split(RegExp(r'\s+')), ['La', 'comprensión']);
      expect(p.boxes.length, 2);
      expect(p.boxes[1].rects.length, 2);
    });

    test('reflow: wrapped lines flow, short lines and gaps stay', () {
      // Column 0.1..0.9. Line 1 is full (next word would not fit) -> space.
      // Line 2 is short (end of paragraph) and is followed by a big gap -> paragraph.
      final words = [
        w('aaaa', 0.10, 0.10, 0.50, 0.12),
        w('bbbb', 0.52, 0.10, 0.90, 0.12, '\n'),
        w('cccc', 0.10, 0.13, 0.50, 0.15),
        w('dd', 0.52, 0.13, 0.60, 0.15, '\n'),
        // "ee" would have fitted after "dd", so the break before it is a real one.
        w('ee', 0.10, 0.16, 0.20, 0.18),
        w('ff', 0.22, 0.16, 0.30, 0.18, '\n'),
        w('gggg', 0.10, 0.25, 0.90, 0.27, '\n'),
      ];
      final p = layoutPage(words, 1, 1.4);
      expect(p.text, 'aaaa bbbb cccc dd\nee ff\n\ngggg');
      expect(tokenize(p.text).length, p.boxes.length);
    });

    test('focus letter box comes from the per-character boxes', () {
      // "hola": focus is index 1 ('o'). Each char 0.1 wide.
      Rect ch(int k) => Rect.fromLTRB(0.1 + k * 0.1, 0.1, 0.2 + k * 0.1, 0.12);
      final words = [
        PageWord(
          'hola',
          [const Rect.fromLTRB(0.1, 0.1, 0.5, 0.12)],
          '\n',
          [for (var k = 0; k < 4; k++) ch(k)],
        ),
      ];
      final p = layoutPage(words, 1, 1.4);
      expect(p.boxes.single.focus, rectMoreOrLessEquals(ch(1), epsilon: 1e-4));
      // Hyphen-joined: "compren-" + "sión" -> "comprensión", focus index 3 ('p').
      Rect c2(int k, double y) =>
          Rect.fromLTRB(k * 0.05, y, k * 0.05 + 0.05, y + 0.02);
      final hy = layoutPage(
        [
          PageWord(
            'compren-',
            [const Rect.fromLTRB(0, 0.1, 0.4, 0.12)],
            '\n',
            [for (var k = 0; k < 8; k++) c2(k, 0.1)],
          ),
          PageWord(
            'sión',
            [const Rect.fromLTRB(0, 0.13, 0.2, 0.15)],
            '\n',
            [for (var k = 0; k < 4; k++) c2(k, 0.13)],
          ),
        ],
        1,
        1.4,
      );
      expect(hy.text, 'comprensión');
      expect(
        hy.boxes.single.focus,
        rectMoreOrLessEquals(c2(3, 0.1), epsilon: 1e-4),
      );
    });

    test('box json round trip keeps the focus box', () {
      final b = WordBox(2, [
        const Rect.fromLTRB(0.1, 0.2, 0.5, 0.3),
      ], const Rect.fromLTRB(0.2, 0.2, 0.25, 0.3));
      final r = WordBox.fromJson(b.toJson());
      expect(r.focus, const Rect.fromLTRB(0.2, 0.2, 0.25, 0.3));
      expect(r.rects.single, const Rect.fromLTRB(0.1, 0.2, 0.5, 0.3));
    });

    test('gapPause: normal spaces and wraps 1, table jumps longer', () {
      // A4-ish page (aspect 1.414); line height 0.015 of the page height.
      WordBox wb(double x0, double y0, double x1) =>
          WordBox(1, [Rect.fromLTRB(x0, y0, x1, y0 + 0.015)]);
      const a = 1.414;
      // Normal space (~0.005 of the width) -> no pause.
      expect(gapPause(wb(0.1, 0.1, 0.2), wb(0.205, 0.1, 0.3), a), 1);
      // Ordinary wrap: next line starts at the left margin just below.
      expect(gapPause(wb(0.7, 0.1, 0.9), wb(0.1, 0.118, 0.2), a), 1);
      // Same row, next cell ~0.06 of the width away (~3 line heights) -> pause.
      expect(
        gapPause(wb(0.1, 0.1, 0.2), wb(0.26, 0.1, 0.3), a),
        greaterThan(1.5),
      );
      // Far column on the same line.
      expect(gapPause(wb(0.1, 0.1, 0.2), wb(0.6, 0.1, 0.7), a), 2.2);
      // Jumps up (multi-line cell -> next cell in the same row).
      expect(gapPause(wb(0.1, 0.2, 0.2), wb(0.5, 0.1, 0.6), a), 2.0);
      // Extra space before the next row.
      expect(gapPause(wb(0.7, 0.1, 0.9), wb(0.1, 0.15, 0.2), a), 1.5);
      // Different page: no extra pause.
      expect(
        gapPause(
          wb(0.1, 0.1, 0.2),
          WordBox(2, [const Rect.fromLTRB(0.1, 0.1, 0.2, 0.115)]),
          a,
        ),
        1,
      );
    });

    test('textGapPause: tabs / many spaces in pasted text', () {
      expect(textGapPause(' '), 1);
      expect(textGapPause('\n'), 1);
      expect(textGapPause('\t'), 1.8);
      expect(textGapPause('    '), 1.8);
    });

    test('box json round trip', () {
      final b = WordBox(3, [const Rect.fromLTRB(0.1, 0.2, 0.3, 0.4)]);
      final r = WordBox.fromJson(b.toJson());
      expect(r.page, 3);
      expect(r.rects.single, const Rect.fromLTRB(0.1, 0.2, 0.3, 0.4));
    });
  });
}
