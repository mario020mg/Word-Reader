import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/reader.dart';
import 'theme.dart';

/// The real PDF pages (pinch to zoom). The current word is marked on its page and
/// the view follows it. Tap a word to jump there.
class PdfPanel extends StatefulWidget {
  const PdfPanel({super.key, required this.reader});
  final ReaderController reader;

  @override
  State<PdfPanel> createState() => _PdfPanelState();
}

class _PdfPanelState extends State<PdfPanel> {
  final _ctl = PdfViewerController();
  bool _ready = false;

  ReaderController get r => widget.reader;

  @override
  void initState() {
    super.initState();
    r.index.addListener(_follow);
  }

  @override
  void dispose() {
    r.index.removeListener(_follow);
    super.dispose();
  }

  /// Rect of word [i]'s first box in document coordinates.
  Rect? _docRect(int i) {
    final b = r.boxes;
    if (b == null || i >= b.length || b[i].rects.isEmpty || !_ctl.isReady) {
      return null;
    }
    final layouts = _ctl.layout.pageLayouts;
    if (b[i].page > layouts.length) return null;
    final pl = layouts[b[i].page - 1];
    final f = b[i].rects.first;
    return Rect.fromLTRB(
      pl.left + f.left * pl.width,
      pl.top + f.top * pl.height,
      pl.left + f.right * pl.width,
      pl.top + f.bottom * pl.height,
    );
  }

  /// Keep the current word in view: only scroll when it has left the view.
  void _follow() {
    if (!_ready || !mounted) return;
    final rect = _docRect(r.index.value);
    if (rect == null) return;
    final vis = _ctl.visibleRect;
    final inner = vis.deflate(vis.shortestSide * 0.06);
    if (inner.contains(rect.topLeft) && inner.contains(rect.bottomRight)) {
      return;
    }
    // Put the word about a third from the top, keeping the horizontal position
    // unless the word is outside it.
    final x = (rect.left >= vis.left && rect.right <= vis.right)
        ? vis.center.dx
        : rect.center.dx;
    final y = rect.center.dy + vis.height * (0.5 - 0.33);
    _ctl.goTo(_ctl.calcMatrixFor(Offset(x, y)), duration: Duration.zero);
  }

  bool _onTap(PdfViewerGeneralTapHandlerDetails d) {
    if (d.type != PdfViewerGeneralTapType.tap || r.boxes == null) return false;
    final pos = d.documentPosition;
    final layouts = _ctl.layout.pageLayouts;
    for (var p = 0; p < layouts.length; p++) {
      final pl = layouts[p];
      if (!pl.contains(pos)) continue;
      final x = (pos.dx - pl.left) / pl.width,
          y = (pos.dy - pl.top) / pl.height;
      final aspect = pl.height / pl.width;
      final tol = 14 / (pl.width * _ctl.currentZoom); // ~14 px on screen
      var best = -1;
      var bestD = double.infinity;
      for (final i in r.pageIdx[p + 1] ?? const <int>[]) {
        for (final f in r.boxes![i].rects) {
          final dx = x < f.left
              ? f.left - x
              : (x > f.right ? x - f.right : 0.0);
          final dy =
              (y < f.top ? f.top - y : (y > f.bottom ? y - f.bottom : 0.0)) *
              aspect;
          final dd = dx * dx + dy * dy;
          if (dd < bestD) {
            bestD = dd;
            best = i;
          }
        }
      }
      if (best >= 0 && bestD <= tol * tol) {
        r.seek(best);
        return true;
      }
      return false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final path = r.pdfPath;
    if (path == null) return const SizedBox.shrink();
    return Container(
      decoration: panelBox(color: C.pdfBg),
      clipBehavior: Clip.antiAlias,
      child: PdfViewer.file(
        path,
        key: ValueKey(path),
        controller: _ctl,
        params: _params,
      ),
    );
  }

  // Built once: new closures on every build would look like changed params to the viewer.
  late final _params = PdfViewerParams(
    backgroundColor: C.pdfBg,
    onViewerReady: (doc, ctl) {
      _ready = true;
      // Jump to the current word once the layout is known.
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
    },
    onGeneralTap: (context, ctl, d) => _onTap(d),
    pageOverlaysBuilder: (context, pageRect, page) => [
      _PageMark(reader: r, page: page.pageNumber),
    ],
  );
}

/// The current-word marker on one page; rebuilds only when the word enters / leaves / moves on this page.
class _PageMark extends StatefulWidget {
  const _PageMark({required this.reader, required this.page});
  final ReaderController reader;
  final int page;

  @override
  State<_PageMark> createState() => _PageMarkState();
}

class _PageMarkState extends State<_PageMark> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    _on = _isHere();
    widget.reader.index.addListener(_onIndex);
  }

  @override
  void dispose() {
    widget.reader.index.removeListener(_onIndex);
    super.dispose();
  }

  bool _isHere() => widget.reader.currentBox?.page == widget.page;

  void _onIndex() {
    final here = _isHere();
    if (here || here != _on) setState(() => _on = here);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.reader.currentBox;
    if (b == null || b.page != widget.page) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth, h = c.maxHeight;
            return Stack(
              children: [
                for (final f in b.rects)
                  Positioned(
                    left: f.left * w - 2,
                    top: f.top * h - 2,
                    width: f.width * w + 4,
                    height: f.height * h + 4,
                    child: Container(
                      decoration: BoxDecoration(
                        color: C.focus.withValues(alpha: 0.30),
                        borderRadius: BorderRadius.circular(3),
                        border: const Border(
                          bottom: BorderSide(color: C.focus, width: 2),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
