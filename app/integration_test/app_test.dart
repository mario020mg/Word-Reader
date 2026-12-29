// End-to-end test on a desktop target (no OCR there). Run with a test PDF:
//   xvfb-run -a flutter test integration_test/app_test.dart -d linux
// Screenshots of each step go to build/shots/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:word_reader/core/reader.dart';
import 'package:word_reader/core/store.dart';
import 'package:word_reader/core/text.dart';
import 'package:word_reader/main.dart';
import 'package:word_reader/ui/camera_view.dart';

const testPdf = 'build/testpdf/doc.pdf';
final rootKey = GlobalKey();

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pump();
  final ro =
      rootKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final img = await ro.toImage(pixelRatio: 1);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final f = File('build/shots/$name.png')..createSync(recursive: true);
    f.writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// Let real async work (PDF, files) run while pumping frames.
Future<void> wait(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

Future<void> until(
  WidgetTester tester,
  bool Function() cond, {
  int seconds = 30,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!cond() && DateTime.now().isBefore(end)) {
    await wait(tester, const Duration(milliseconds: 100));
  }
  expect(cond(), isTrue, reason: 'timed out');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PDF reading end to end', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pdfrxFlutterInitialize();
    final base = Directory.systemTemp.createTempSync('wr_test');
    final store = Store();
    await store.init(baseDir: base);
    final r = ReaderController(store);

    // Phone-sized window.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    await tester.pumpWidget(
      RepaintBoundary(
        key: rootKey,
        child: WordReaderApp(reader: r),
      ),
    );
    await shot(tester, '0_empty');

    // ---- open a text PDF
    final t0 = DateTime.now();
    await tester.runAsync(
      () => r.openFile(File(testPdf).absolute.path, 'doc.pdf'),
    );
    await until(tester, () => r.words.isNotEmpty && r.pdf != null);
    debugPrint(
      'load: ${DateTime.now().difference(t0).inMilliseconds} ms, ${r.words.length} words, '
      '${r.pageSizes.length} pages, boxes ${r.boxes?.length}, status "${r.status}"',
    );
    expect(r.boxes!.length, r.words.length);
    final bad = r.boxes!.where(
      (b) => b.rects.any(
        (x) =>
            x.left < -0.01 ||
            x.top < -0.01 ||
            x.right > 1.01 ||
            x.bottom > 1.01 ||
            x.width <= 0 ||
            x.height <= 0,
      ),
    );
    expect(bad, isEmpty, reason: 'boxes outside the page');
    final comp = r.words.indexOf('comprensión');
    expect(comp, isNonNegative, reason: 'hyphenated word joined');
    expect(r.boxes![comp].rects.length, 2);
    // Exact focus-letter boxes from PDFium's per-character boxes.
    final withFocus = r.boxes!.where((b) => b.focus != null).length;
    debugPrint(
      'words with an exact focus-letter box: $withFocus / ${r.words.length}',
    );
    expect(withFocus, greaterThan(r.words.length * 0.95));
    // The focus box lies inside its word box.
    for (final b in r.boxes!.where((b) => b.focus != null)) {
      final c = b.focus!.center;
      expect(
        b.rects.any((x) => x.inflate(0.002).contains(c)),
        isTrue,
        reason: 'focus outside its word',
      );
    }
    debugPrint('first words: ${r.words.take(20).join(' ')}');

    // ---- extra pause on big gaps (table cells), not on normal text
    final gapWords = <String>[];
    for (var i = 0; i < r.words.length - 1; i++) {
      final paraStart = i > 0 && r.wordPara[i] != r.wordPara[i - 1];
      if (!paraStart && r.pauseFor(i) > delayMultiplier(r.words[i])) {
        gapWords.add('${r.words[i]}→${r.words[i + 1]}');
      }
    }
    debugPrint('extra gap pauses (${gapWords.length}): ${gapWords.join('  ')}');
    final cell = r.words.indexOf('Hidalgo');
    expect(
      r.pauseFor(cell),
      greaterThan(1.5),
      reason: 'table cell → definition',
    );
    expect(
      gapWords.length,
      lessThan(r.words.length * 0.05),
      reason: 'too many false pauses',
    );

    // ---- paragraph starts get extra time; word length keeps the average speed
    final para2 = r.paragraphs[2].wordStart;
    debugPrint(
      'paragraph start "${r.words[para2]}": x${r.timeFactor(para2).toStringAsFixed(2)}',
    );
    expect(r.pauseFor(para2), greaterThanOrEqualTo(paragraphStartPause));
    // Average speed: walk the text the way playback does (a pair is one flash),
    // without pauses. Pairs save time (two words at ~1.6), so the average per
    // word may end a bit under 1 — reading slightly faster, never slower.
    r.setPunct(false);
    var sum = 0.0, pairsN = 0, splitN = 0;
    for (var i = 0; i < r.words.length;) {
      sum += r.timeFactor(i);
      if (r.isSplit(i)) splitN++;
      if (r.pairs(i)) {
        pairsN++;
        i += 2;
      } else {
        i++;
      }
    }
    debugPrint(
      'average time per word: x${(sum / r.words.length).toStringAsFixed(3)}, '
      'pairs $pairsN, split words $splitN',
    );
    expect(sum / r.words.length, inInclusiveRange(0.85, 1.05));
    r.setOpt('pair', false);
    final de = r.words.indexOf('de'), long = r.words.indexOf('añadidura');
    debugPrint(
      '"de" x${r.timeFactor(de).toStringAsFixed(2)}, "añadidura" x${r.timeFactor(long).toStringAsFixed(2)}',
    );
    expect(r.timeFactor(de), lessThan(r.timeFactor(long)));
    r.setOpt('pair', true);
    r.setPunct(true);

    // ---- word display: a pair, a split long word, the options panel
    r.setView('text');
    final pairAt = List.generate(r.words.length, (i) => i).firstWhere(r.pairs);
    r.seek(pairAt);
    await wait(tester, const Duration(milliseconds: 400));
    debugPrint('pair shown: "${r.displayWord}"');
    await shot(tester, '1a_pair');
    // Phrase around the word: dimmed context, slides left word by word.
    final ast = r.words.indexOf('astillero,');
    r.seek(ast);
    await wait(tester, const Duration(milliseconds: 400));
    await shot(tester, '1d_phrase');
    r.seek(ast + 1);
    await wait(tester, const Duration(milliseconds: 400));
    await shot(tester, '1e_phrase_next');
    final longAt = r.words.indexWhere((x) => letterCount(x) > splitLongerThan);
    r.seek(longAt);
    await wait(tester, const Duration(milliseconds: 400));
    debugPrint('split shown: "${r.displayWord}"');
    expect(r.displayWord, endsWith('-'));
    await shot(tester, '1b_split');
    await tester.tap(find.byTooltip('Reading options'));
    await wait(tester, const Duration(seconds: 1));
    await shot(tester, '1c_options');
    await tester.tapAt(const Offset(20, 20)); // close the sheet
    await wait(tester, const Duration(seconds: 1));
    r.setView('pdf');

    // ---- rewind on resume: play, pause, play -> 4 words back
    r.seek(200);
    r.play();
    await wait(tester, const Duration(milliseconds: 1500));
    r.pause();
    final pausedAt = r.index.value;
    r.play();
    debugPrint('paused at $pausedAt, resumed at ${r.index.value}');
    expect(r.index.value, pausedAt - 4);
    r.pause();

    // ---- PDF view with the marker
    final w = r.words.indexOf('astillero,');
    r.seek(w);
    await wait(tester, const Duration(seconds: 3));
    await shot(tester, '1_pdf');

    // ---- camera mode
    r.setCamera(true);
    await wait(tester, const Duration(seconds: 3));
    await shot(tester, '2_camera');

    // ---- pinch to zoom the camera: fingers spread from 40 px to 200 px apart
    var fingerId = 100;
    Future<void> pinch(double from, double to) async {
      final centre = tester.getCenter(find.byType(CameraView));
      final f1 = await tester.startGesture(
        centre - Offset(from / 2, 0),
        pointer: fingerId++,
      );
      final f2 = await tester.startGesture(
        centre + Offset(from / 2, 0),
        pointer: fingerId++,
      );
      const steps = 20;
      final d = (to - from) / 2 / steps;
      for (var k = 0; k < steps; k++) {
        await f1.moveBy(Offset(-d, 0));
        await f2.moveBy(Offset(d, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await shot(tester, to > from ? '2b_camera_pinching' : '2e_pinching_in');
      await f1.up();
      await f2.up();
      await tester.pump();
    }

    await pinch(40, 200);
    debugPrint('camera zoom after pinch out: ${r.camZoom.toStringAsFixed(2)}');
    expect(r.camZoom, greaterThan(1.8));
    await wait(
      tester,
      const Duration(seconds: 3),
    ); // sharp tiles for the new zoom
    await shot(tester, '2c_camera_zoom2');
    // Once the view is sharp, no more tiles are drawn while nothing moves.
    final tilesBefore = debugTileRenders;
    await wait(tester, const Duration(seconds: 2));
    debugPrint(
      'tiles drawn while idle: ${debugTileRenders - tilesBefore} (total $debugTileRenders)',
    );
    expect(debugTileRenders - tilesBefore, 0);
    // Pinch in.
    final before = r.camZoom;
    await pinch(200, 40);
    debugPrint('camera zoom after pinch in: ${r.camZoom.toStringAsFixed(2)}');
    expect(r.camZoom, lessThan(before * 0.6));
    r.setCamZoom(0.6);
    await wait(tester, const Duration(seconds: 3));
    await shot(tester, '2d_camera_zoom06');
    r.setCamZoom(1);
    await wait(tester, const Duration(seconds: 2));
    // A word on the two-column page.
    r.seek(r.words.lastIndexOf('foolishness,'));
    await wait(tester, const Duration(seconds: 3));
    await shot(tester, '3_camera_columns');

    // ---- playback
    r.setWpm(1500);
    r.seek(0);
    final start = r.index.value;
    r.play();
    await wait(tester, const Duration(seconds: 4));
    r.pause();
    final advanced = r.index.value - start;
    debugPrint('played 4 s at 1500 wpm: $advanced words');
    expect(advanced, greaterThan(40));
    await shot(tester, '4_camera_after_play');

    // ---- text view
    r.setCamera(false);
    r.setView('text');
    r.seek(w);
    await wait(tester, const Duration(seconds: 1));
    await shot(tester, '5_text');

    // ---- wide layout (tablet / desktop)
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    r.setView('pdf');
    await wait(tester, const Duration(seconds: 3));
    await shot(tester, '6_wide_pdf');

    // ---- save & resume in a fresh controller
    final idx = r.index.value;
    await tester.runAsync(r.saveNow);
    final r2 = ReaderController(store);
    await tester.runAsync(r2.restore);
    debugPrint(
      'restored: pdf ${r2.pdf != null}, words ${r2.words.length}, index ${r2.index.value}, '
      'boxes ${r2.boxes?.length}, status "${r2.status}"',
    );
    expect(r2.pdf, isNotNull);
    expect(r2.words.length, r.words.length);
    expect(r2.index.value, idx);
    expect(r2.boxes!.length, r2.words.length);

    // ---- pasted text replaces the PDF
    expect(
      r.loadUserText('Hola mundo. Esto es una prueba de lectura rápida.'),
      isTrue,
    );
    await wait(tester, const Duration(milliseconds: 500));
    expect(r.pdf, isNull);
    expect(r.words.length, 9);
    await shot(tester, '7_pasted');

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    r2.dispose();
  });
}
