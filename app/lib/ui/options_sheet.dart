import 'package:flutter/material.dart';

import '../core/reader.dart';
import 'theme.dart';

/// Bottom sheet with the reading tweaks; each one can be switched off.
Future<void> showReadingOptions(BuildContext context, ReaderController r) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: C.panel,
    showDragHandle: true,
    builder: (context) => ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        Widget sw(
          String title,
          String sub,
          bool value,
          ValueChanged<bool> on,
        ) => SwitchListTile(
          title: Text(title),
          subtitle: Text(
            sub,
            style: const TextStyle(color: C.muted, fontSize: 13),
          ),
          value: value,
          onChanged: on,
        );
        Widget opt(String key, String title, String sub) =>
            sw(title, sub, r.opt(key), (v) => r.setOpt(key, v));
        Widget head(String s) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Text(
            s.toUpperCase(),
            style: const TextStyle(
              color: C.muted,
              fontSize: 12,
              letterSpacing: 1.1,
            ),
          ),
        );
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    'Reading options',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
                head('Timing'),
                sw(
                  'Time each word by how hard it is',
                  'Short and common words faster; long, rare words, numbers, codes, names and titles slower. Your WPM stays the same on average.',
                  r.lengthTiming,
                  r.setLengthTiming,
                ),
                sw(
                  'Pauses',
                  'Longer on punctuation, brackets and dashes, new paragraphs and big gaps (tables, columns).',
                  r.punct,
                  r.setPunct,
                ),
                opt(
                  'micro',
                  'Short breath every few sentences',
                  'A small extra pause every 4th sentence (needs Pauses on).',
                ),
                head('Flow'),
                opt(
                  'warmup',
                  'Warm-up',
                  'Start a bit slower after Play and reach your speed over ~10 words.',
                ),
                opt(
                  'rewind',
                  'Rewind on resume',
                  'After a pause, continue 4 words back to pick up the thread.',
                ),
                opt(
                  'smooth',
                  'Smooth speed changes',
                  'Changing the speed while reading eases in over a few words.',
                ),
                head('Words'),
                opt(
                  'split',
                  'Split very long words',
                  'Words over 13 letters are shown in two parts.',
                ),
                opt(
                  'pair',
                  'Pair tiny words',
                  'Two tiny words like "de la" or "in the" in one flash.',
                ),
                opt(
                  'phrase',
                  'Show the phrase around the word',
                  'The words before and after stay visible, dimmed, on the same line. The phrase slides left as you read, so you can glance at the context.',
                ),
                head('Reading on the PDF page'),
                opt(
                  'onlyLine',
                  'Show only the current line',
                  'Covers the lines above and below so they don’t distract.',
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    ),
  );
}
