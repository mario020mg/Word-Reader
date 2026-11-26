import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/reader.dart';
import '../core/text.dart';
import 'theme.dart';
import 'word_display.dart';

/// Camera mode: the real PDF page, zoomed in, moved so the current word's focus
/// letter sits on the centre of the box. Only the page position changes per word.
///
/// Drawing: a quick low-res image of the whole page sits underneath (never an
/// empty view, instant page changes), and sharp tiles at full screen resolution
/// are drawn around the words coming up next. Pinch to zoom (double-tap resets):
/// while pinching everything just scales; tiles are redrawn for the new zoom after.
class CameraView extends StatefulWidget {
  const CameraView({super.key, required this.reader, required this.fontSize});
  final ReaderController reader;
  final double fontSize;

  @override
  State<CameraView> createState() => _CameraViewState();
}

/// Whole page, low-res, drawn for [target].
class _Base {
  ui.Image? image;
  double target = 0;
  bool busy = false;
}

/// Sharp tile: [rect] in page coordinates (logical px) at [target].
class _Tile {
  _Tile(this.image, this.page, this.target, this.rect);
  final ui.Image image;
  final int page;
  final double target;
  final Rect rect;
}

const _basePixels = 2.5e6; // low-res whole page
const _tilePixels = 6e6; // one sharp tile
const _maxTiles = 4;
const _lookAhead = 8; // words ahead that should already be sharp

/// Number of sharp tiles drawn so far (tests use it to check drawing settles).
@visibleForTesting
int debugTileRenders = 0;

class _CameraViewState extends State<CameraView> {
  final _bases = <int, _Base>{};
  final _tiles = <_Tile>[];
  final _medians = <int, double>{};
  bool _tileBusy = false;
  PdfDocument? _doc;
  int _gen = -1;
  double _lastMedian = 0;
  double _dpr = 1;
  Size _box = Size.zero;
  double _unit = 0; // target word height at zoom 1 (30% of the box height)
  double? _live; // zoom while pinching
  double _pinchStart = 1;

  ReaderController get r => widget.reader;
  double get _committed => _unit * r.camZoom;
  double get _effective => _unit * (_live ?? r.camZoom);

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final b in _bases.values) {
      b.image?.dispose();
    }
    for (final t in _tiles) {
      t.image.dispose();
    }
    _bases.clear();
    _tiles.clear();
    _medians.clear();
  }

  PdfPage? _page(int p) {
    final doc = r.pdf;
    return doc == null || p < 1 || p > doc.pages.length
        ? null
        : doc.pages[p - 1];
  }

  /// Typical word height on page [p] (PDF points); pages without words yet reuse the last one.
  double _median(int p, PdfPage page) {
    final cached = _medians[p];
    if (cached != null) return cached;
    final hs = <double>[
      for (final i in r.pageIdx[p] ?? const <int>[])
        if (r.boxes![i].rects.isNotEmpty)
          r.boxes![i].rects.first.height * page.height,
    ]..sort();
    if (hs.isEmpty) return _lastMedian > 0 ? _lastMedian : 12;
    return _medians[p] = _lastMedian = hs[hs.length ~/ 2];
  }

  /// Page size on screen (logical px) when a typical word is [target] px tall.
  Size _pageSize(int p, PdfPage page, double target) {
    final z = target / _median(p, page);
    return Size(page.width * z, page.height * z);
  }

  /// Where the focus letter starts / ends across the word (0..1), from relative glyph widths.
  static (double, double) _focusSpan(String word) {
    const style = TextStyle(fontSize: 20, fontFamily: 'serif');
    double width(String s) => (TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
    )..layout()).width;
    final total = width(word);
    if (total <= 0) return (0.3, 0.4);
    final k = orpIndex(word);
    return (
      (width(word.substring(0, k)) / total).clamp(0.0, 1.0),
      (width(word.substring(0, k + 1)) / total).clamp(0.0, 1.0),
    );
  }

  /// Box of word [i]'s focus letter in page fractions, and the word box (line) it's on.
  /// Exact when the PDF gave per-character boxes; otherwise estimated inside the word.
  (Rect, Rect)? _focusRect(int i) {
    final b = r.boxes![i];
    if (b.rects.isEmpty) return null;
    final f = b.focus;
    if (f != null) {
      final line = b.rects.firstWhere(
        (x) => x.contains(f.center),
        orElse: () => b.rects.first,
      );
      return (f, line);
    }
    final w = b.rects.first;
    final (a, z) = _focusSpan(r.words[i]);
    return (
      Rect.fromLTRB(
        w.left + w.width * a,
        w.top,
        w.left + w.width * z,
        w.bottom,
      ),
      w,
    );
  }

  /// Focus point of word [i] in page coordinates at [target]: the focus letter's
  /// centre horizontally, the word's line centre vertically (glyph boxes vary in height).
  Offset? _focus(int i, double target) {
    final b = r.boxes![i];
    final page = _page(b.page);
    final fr = _focusRect(i);
    if (page == null || fr == null) return null;
    final s = _pageSize(b.page, page, target);
    final (f, line) = fr;
    return Offset(f.center.dx * s.width, line.center.dy * s.height);
  }

  // ---------------- drawing pages / tiles (async) ----------------

  void _ensureBase(int p) {
    final b = _bases.putIfAbsent(p, _Base.new);
    if (b.busy || (b.image != null && b.target == _committed)) return;
    _renderBase(p, b, _committed);
  }

  Future<void> _renderBase(int p, _Base b, double target) async {
    final page = _page(p);
    if (page == null) return;
    final doc = r.pdf;
    b.busy = true;
    try {
      final s = _pageSize(p, page, target);
      var px = math.min(_dpr, 2.0);
      if (s.width * s.height * px * px > _basePixels) {
        px = math.sqrt(_basePixels / (s.width * s.height));
      }
      final img = await page.render(
        fullWidth: s.width * px,
        fullHeight: s.height * px,
        backgroundColor: 0xffffffff,
      );
      if (img == null) return;
      final ui.Image image;
      try {
        image = await img.createImage();
      } finally {
        img.dispose();
      }
      if (!mounted || r.pdf != doc || _bases[p] != b) {
        image.dispose();
        return;
      }
      final old = b.image;
      b
        ..image = image
        ..target = target;
      setState(() {});
      if (old != null) _disposeLater(old);
    } catch (e) {
      debugPrint('camera base $p: $e');
    } finally {
      b.busy = false;
    }
  }

  void _evictPages(int p) {
    _bases.removeWhere((n, b) {
      if (n >= p - 1 && n <= p + 1) return false;
      final img = b.image;
      if (img != null) _disposeLater(img);
      return true;
    });
  }

  /// Free an image only after the next frame: the frame being built may still show it.
  void _disposeLater(ui.Image img) {
    WidgetsBinding.instance.addPostFrameCallback((_) => img.dispose());
  }

  /// The box-sized area around word [j]'s focus point (page coords at [target]).
  Rect? _viewOf(int j, double target) {
    final b = r.boxes![j];
    final page = _page(b.page);
    final c = _focus(j, target);
    if (page == null || c == null) return null;
    final ps = _pageSize(b.page, page, target);
    final v = Rect.fromCenter(
      center: c,
      width: _box.width,
      height: _box.height,
    ).intersect(Offset.zero & ps);
    return v.isEmpty ? null : v;
  }

  /// Is [view] on page [p] fully inside a sharp tile drawn at [target]?
  /// (Inflated: Rect.contains excludes the right / bottom edge, and at the page
  /// border the view and the tile end at exactly the same place.)
  bool _covered(int p, Rect view, double target) => _tiles.any(
    (t) =>
        t.page == p &&
        t.target == target &&
        t.rect.inflate(1).contains(view.topLeft) &&
        t.rect.inflate(1).contains(view.bottomRight),
  );

  /// Make sure the current word and the next ones close to it are covered by a
  /// sharp tile; draw one if not. Only words within ~2 boxes of the current one
  /// are prepared, so the few kept tiles never push out the one in use.
  void _ensureTiles(int i) {
    if (_tileBusy || _live != null) return;
    final target = _committed;
    final here = _viewOf(i, target);
    if (here == null) return;
    final p0 = r.boxes![i].page;
    for (var j = i; j < math.min(i + _lookAhead, r.words.length); j++) {
      final b = r.boxes![j];
      final page = _page(b.page);
      final view = _viewOf(j, target);
      if (page == null || view == null) continue;
      if (b.page != p0 ||
          (view.center.dx - here.center.dx).abs() > _box.width * 2 ||
          (view.center.dy - here.center.dy).abs() > _box.height * 1.6) {
        break; // far enough ahead: prepared when we get closer
      }
      if (_covered(b.page, view, target)) continue;
      final ps = _pageSize(b.page, page, target);
      // Tile from a bit left of this word, 3 boxes wide, ~2.6 boxes tall (this line and the next ones).
      final rect = Rect.fromLTWH(
        view.left - _box.width * 0.3,
        view.top - _box.height * 0.6,
        _box.width * 3,
        _box.height * 2.6,
      ).intersect(Offset.zero & ps);
      _renderTile(b.page, page, rect, ps, target, keep: here);
      return;
    }
  }

  Future<void> _renderTile(
    int p,
    PdfPage page,
    Rect rect,
    Size ps,
    double target, {
    required Rect keep,
  }) async {
    final doc = r.pdf;
    _tileBusy = true;
    try {
      var px = math.min(_dpr, 3.0);
      if (rect.width * rect.height * px * px > _tilePixels) {
        px = math.sqrt(_tilePixels / (rect.width * rect.height));
      }
      final x = (rect.left * px).floor(), y = (rect.top * px).floor();
      final w = (rect.width * px).ceil(), h = (rect.height * px).ceil();
      final img = await page.render(
        x: x,
        y: y,
        width: w,
        height: h,
        fullWidth: ps.width * px,
        fullHeight: ps.height * px,
        backgroundColor: 0xffffffff,
      );
      if (img == null) return;
      final ui.Image image;
      try {
        image = await img.createImage();
      } finally {
        img.dispose();
      }
      if (!mounted || r.pdf != doc) {
        image.dispose();
        return;
      }
      debugTileRenders++;
      _tiles.add(
        _Tile(image, p, target, Rect.fromLTWH(x / px, y / px, w / px, h / px)),
      );
      // Keep the newest few: drop old-zoom tiles first, then the oldest one,
      // but never the tile under the current word ([keep]).
      bool inUse(_Tile t) =>
          t.page == p &&
          t.target == target &&
          t.rect.inflate(1).contains(keep.topLeft) &&
          t.rect.inflate(1).contains(keep.bottomRight);
      while (_tiles.length > _maxTiles) {
        var k = _tiles.indexWhere((t) => t.target != target);
        if (k < 0) k = _tiles.indexWhere((t) => !inUse(t));
        if (k < 0) break;
        _disposeLater(_tiles.removeAt(k).image);
      }
      setState(() {});
    } catch (e) {
      debugPrint('camera tile $p: $e');
    } finally {
      _tileBusy = false;
    }
  }

  // ---------------- gestures ----------------

  void _onScaleStart(ScaleStartDetails d) => _pinchStart = _live ?? r.camZoom;

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount < 2) return;
    setState(
      () => _live = (_pinchStart * d.scale).clamp(
        ReaderController.camZoomMin,
        ReaderController.camZoomMax,
      ),
    );
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final z = _live;
    if (z == null) return;
    _live = null;
    r.setCamZoom(z); // redraws the sharp tiles for the new zoom
  }

  void _onWheel(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      r.setCamZoom(r.camZoom * math.pow(1.1, -e.scrollDelta.dy / 40));
    }
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    _dpr = MediaQuery.devicePixelRatioOf(context);
    if (r.pdf != _doc || r.generation != _gen) {
      _clear();
      _doc = r.pdf;
      _gen = r.generation;
    }
    return LayoutBuilder(
      builder: (context, c) {
        _box = c.biggest;
        _unit = (c.maxHeight * 0.3).roundToDouble();
        final cx = c.maxWidth / 2, cy = c.maxHeight / 2;
        final view = ValueListenableBuilder<int>(
          valueListenable: r.index,
          builder: (context, i, _) {
            final fallback = Center(
              child: SizedBox(
                height: 80,
                child: WordDisplay(reader: r, fontSize: widget.fontSize),
              ),
            );
            final b = r.currentBox;
            final page = b == null ? null : _page(b.page);
            if (b == null || page == null || b.rects.isEmpty) return fallback;
            final p = b.page;
            _ensureBase(p);
            if (_page(p + 1) != null) {
              _ensureBase(p + 1); // next page ready before we get there
            }
            _evictPages(p);
            _ensureTiles(i);

            final eff = _effective;
            final ps = _pageSize(p, page, eff);
            final f = _focus(i, eff)!;
            final dx = cx - f.dx, dy = cy - f.dy;
            final base = _bases[p];
            final tiles = _tiles.where((t) => t.page == p).toList();
            if (base?.image == null && tiles.isEmpty) return fallback;

            final (focusBox, box) = _focusRect(i)!;
            final hole = Rect.fromLTRB(
              box.left * ps.width + dx - 3,
              box.top * ps.height + dy - 2,
              box.right * ps.width + dx + 3,
              box.bottom * ps.height + dy + 2,
            );
            // The focus letter's area on screen; its ink is turned red.
            final letter = Rect.fromLTRB(
              focusBox.left * ps.width + dx,
              box.top * ps.height + dy,
              focusBox.right * ps.width + dx,
              box.bottom * ps.height + dy,
            );
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                const Positioned.fill(child: ColoredBox(color: Colors.white)),
                if (base?.image != null)
                  Positioned(
                    left: dx,
                    top: dy,
                    width: ps.width,
                    height: ps.height,
                    child: RawImage(
                      image: base!.image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                for (final t in tiles)
                  Positioned(
                    left: dx + t.rect.left * eff / t.target,
                    top: dy + t.rect.top * eff / t.target,
                    width: t.rect.width * eff / t.target,
                    height: t.rect.height * eff / t.target,
                    child: RawImage(
                      image: t.image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _Spotlight(
                      hole,
                      letter,
                      onlyLine: r.opt('onlyLine'),
                    ),
                  ),
                ),
              ],
            );
          },
        );
        return Listener(
          onPointerSignal: _onWheel,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            onDoubleTap: () => r.setCamZoom(1),
            child: Stack(
              children: [
                Positioned.fill(child: view),
                if (_live != null)
                  Positioned(
                    top: 8,
                    right: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: C.bg.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          '×${_live!.toStringAsFixed(1)}',
                          style: const TextStyle(color: C.text, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Turns the focus letter red and dims everything except the current word.
class _Spotlight extends CustomPainter {
  _Spotlight(this.hole, this.letter, {required this.onlyLine});
  final Rect hole, letter;

  /// Cover everything above and below the current line (two dark bands).
  final bool onlyLine;

  @override
  void paint(Canvas canvas, Size size) {
    // "Lighten" keeps the lighter of page and red: white paper stays white, black
    // ink becomes red. So the PDF's own letter turns red, in its own font.
    canvas.drawRect(
      letter,
      Paint()
        ..color = C.focus
        ..blendMode = BlendMode.lighten,
    );
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(hole, const Radius.circular(4)));
    canvas.drawPath(path, Paint()..color = C.bg.withValues(alpha: 0.42));
    if (onlyLine) {
      // The line is the word's height plus a little room for accents / descenders.
      final pad = hole.height * 0.18;
      final band = Paint()..color = C.bg;
      canvas.drawRect(Rect.fromLTRB(0, 0, size.width, hole.top - pad), band);
      canvas.drawRect(
        Rect.fromLTRB(0, hole.bottom + pad, size.width, size.height),
        band,
      );
    }
  }

  @override
  bool shouldRepaint(_Spotlight old) =>
      old.hole != hole || old.letter != letter || old.onlyLine != onlyLine;
}
