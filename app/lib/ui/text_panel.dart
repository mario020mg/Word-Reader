import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../core/reader.dart';
import 'theme.dart';

/// The full text, one list item per paragraph. The current word is highlighted
/// (only its paragraph rebuilds) and the list follows it. Tap a word to jump there.
class TextPanel extends StatefulWidget {
  const TextPanel({super.key, required this.reader});
  final ReaderController reader;

  @override
  State<TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends State<TextPanel> {
  final _items = ItemScrollController();
  final _positions = ItemPositionsListener.create();

  ReaderController get r => widget.reader;

  @override
  void initState() {
    super.initState();
    r.index.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void dispose() {
    r.index.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (!_items.isAttached || r.wordPara.isEmpty) return;
    final para = r.wordPara[r.index.value.clamp(0, r.wordPara.length - 1)];
    final visible = _positions.itemPositions.value.any(
      (p) =>
          p.index == para &&
          p.itemLeadingEdge < 0.85 &&
          p.itemTrailingEdge > 0.1,
    );
    if (!visible) _items.jumpTo(index: para, alignment: 0.25);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: panelBox(),
      clipBehavior: Clip.antiAlias,
      child: ScrollablePositionedList.builder(
        key: ValueKey(r.generation),
        itemScrollController: _items,
        itemPositionsListener: _positions,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        itemCount: r.paragraphs.length,
        itemBuilder: (context, i) => _ParagraphView(
          key: ValueKey('${r.generation}/$i'),
          reader: r,
          para: i,
        ),
      ),
    );
  }
}

class _ParagraphView extends StatefulWidget {
  const _ParagraphView({super.key, required this.reader, required this.para});
  final ReaderController reader;
  final int para;

  @override
  State<_ParagraphView> createState() => _ParagraphViewState();
}

class _ParagraphViewState extends State<_ParagraphView> {
  final _key = GlobalKey();
  int _hl = -1;
  List<(int, int, int)> _spans =
      []; // (text start, text end, word index) per word span

  ReaderController get r => widget.reader;
  Paragraph get p => r.paragraphs[widget.para];

  @override
  void initState() {
    super.initState();
    _hl = _highlight();
    r.index.addListener(_onIndex);
  }

  @override
  void dispose() {
    r.index.removeListener(_onIndex);
    super.dispose();
  }

  int _highlight() {
    final i = r.index.value;
    return i >= p.wordStart && i < p.wordEnd ? i : -1;
  }

  void _onIndex() {
    final h = _highlight();
    if (h != _hl) setState(() => _hl = h);
  }

  void _onTap(TapUpDetails d) {
    final ro = _key.currentContext?.findRenderObject();
    if (ro is! RenderParagraph) return;
    final pos = ro
        .getPositionForOffset(ro.globalToLocal(d.globalPosition))
        .offset;
    for (final (s, e, w) in _spans) {
      if (pos >= s && pos <= e) {
        r.seek(w);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = r.text;
    final spans = <InlineSpan>[];
    _spans = [];
    var off = 0;
    var prevEnd = -1;
    for (var k = p.tokStart; k < p.tokEnd; k++) {
      final t = r.tokens[k];
      if (prevEnd >= 0 && t.start > prevEnd) {
        final gap = text.substring(prevEnd, t.start);
        spans.add(TextSpan(text: gap));
        off += gap.length;
      }
      final s = text.substring(t.start, t.end);
      final w = r.tokenWord[k];
      TextStyle? style;
      if (w < 0) {
        style = const TextStyle(
          color: Color(0xff4a4f5a),
          decoration: TextDecoration.lineThrough,
        );
      } else {
        _spans.add((off, off + s.length, w));
        if (w == _hl) {
          style = const TextStyle(
            color: Colors.white,
            backgroundColor: Color(0xc0ff4d4d),
          );
        }
      }
      spans.add(TextSpan(text: s, style: style));
      off += s.length;
      prevEnd = t.end;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTapUp: _onTap,
        child: Text.rich(
          TextSpan(children: spans),
          key: _key,
          style: const TextStyle(
            color: Color(0xffb9bec9),
            fontSize: 15.5,
            height: 1.55,
          ),
        ),
      ),
    );
  }
}
