// The reader's state and logic: words, position, playback, speed, the PDF the
// text came from (with a box per word), progressive OCR and saving/resuming.
//
// The current word index is a separate ValueNotifier ([index]) so that moving to
// the next word only rebuilds the few widgets that show it; notifyListeners() is
// for the rarer changes (status, playing, settings, content).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'layout.dart';
import 'pdf_source.dart';
import 'store.dart';
import 'text.dart';

const wpmMin = 50, wpmMax = 5000;
const ocrFirstPages = 3; // start reading after this many OCR'd pages

/// A paragraph of the text view: token range and word range.
class Paragraph {
  Paragraph(this.tokStart, this.tokEnd, this.wordStart, this.wordEnd);
  final int tokStart, tokEnd, wordStart, wordEnd;
}

class OcrProgress {
  OcrProgress(this.page, this.total);
  int page;
  final int total;
}

class ReaderController extends ChangeNotifier {
  ReaderController(this.store);
  final Store store;

  // ---- settings
  int wpm = 300;
  bool punct = true;
  bool camera = false;
  // Time each word by how hard it is: length, common / rare, numbers, names
  // (averaged so the overall WPM stays what you chose).
  bool lengthTiming = true;

  /// Reading tweaks, each can be switched off in the options panel.
  static const optionDefaults = <String, bool>{
    'warmup': true, // start a bit slower after Play, ramp up over ~10 words
    'rewind': true, // resume a few words back after a pause
    'split': true, // very long words shown in two parts
    'pair': true, // two tiny words in one flash ("de la")
    'smooth': true, // speed changes ease in over a few words
    'micro': true, // a short breath every few sentences
    'onlyLine': true, // camera mode: hide the lines above / below
    'phrase': true, // word view: dimmed words before / after on the same line
  };
  final opts = Map<String, bool>.of(optionDefaults);
  bool opt(String k) => opts[k] ?? false;

  List<double> _diff = []; // per word: relative reading effort
  double _diffSum = 0;
  double camZoom =
      1.0; // camera-mode zoom (pinch), 1 = word about 30% of the box height
  String view = 'pdf'; // preferred panel when a PDF is attached: 'pdf' | 'text'

  // ---- content
  String text = '';
  List<Token> tokens = [];
  List<String> words = [];
  List<int> wordToken = []; // word index -> token index
  List<int> tokenWord = []; // token index -> word index (or -1 for junk)
  List<Paragraph> paragraphs = [];
  List<int> wordPara = []; // word index -> paragraph index
  int contentVersion = 0; // bumped whenever words / paragraphs change
  int generation =
      0; // bumped only when a new text replaces the old one (not on append)

  // ---- PDF the text came from
  PdfDocument? pdf;
  String? pdfPath;
  List<Size> pageSizes = [];
  bool textLayer = true;
  List<WordBox>? layout; // per token
  List<WordBox>? boxes; // per word (same objects)
  Map<int, List<int>> pageIdx = {}; // page -> word indices

  // ---- playback
  final index = ValueNotifier<int>(0);

  /// 0 / 1: which half of a long word that is shown in two parts.
  final part = ValueNotifier<int>(0);
  bool playing = false, finished = false, waiting = false;
  int _warm = 0; // words left in the warm-up after Play
  bool _rewindPending = false; // paused while playing: resume a little earlier
  double _effWpm = 300; // eases towards wpm when 'smooth' is on
  int _sentences = 0; // sentences read since Play (for micro-breaks)
  OcrProgress? ocr;
  String status = 'Paste text or open a PDF, then press Start.';
  bool statusError = false;

  Timer? _timer, _saveTimer;
  int _job = 0; // bumped to cancel a running file load / OCR
  Ocr? _ocr;

  bool get hasBoxes => pdf != null && boxes != null;
  WordBox? get currentBox {
    final b = boxes;
    final i = index.value;
    return b != null && i < b.length ? b[i] : null;
  }

  // ======================= loading text =======================

  /// Build words / paragraphs from [t]. [lay] has one box per token (or null).
  void _setText(String t, {List<WordBox>? lay}) {
    final toks = parseText(t);
    if (lay != null && lay.length != toks.length) {
      debugPrint('layout mismatch: ${lay.length} boxes, ${toks.length} tokens');
      lay = null;
    }
    text = t;
    tokens = [];
    words = [];
    _diff = [];
    _diffSum = 0;
    _rewindPending = false;
    part.value = 0;
    wordToken = [];
    tokenWord = [];
    paragraphs = [];
    wordPara = [];
    layout = lay == null ? null : [];
    boxes = lay == null ? null : [];
    pageIdx = {};
    _addTokens(t, 0, toks, lay);
    contentVersion++;
    generation++;
  }

  /// Append tokens of [src] (whose offsets are relative to [offset] in [text]).
  void _addTokens(
    String src,
    int offset,
    List<Token> toks,
    List<WordBox>? lay,
  ) {
    final paraBreak = RegExp(r'\n\s*\n');
    var paraTok = tokens.length, paraWord = words.length;
    void closePara() {
      if (tokens.length > paraTok) {
        paragraphs.add(
          Paragraph(paraTok, tokens.length, paraWord, words.length),
        );
      }
      paraTok = tokens.length;
      paraWord = words.length;
    }

    var prevEnd = 0;
    for (var k = 0; k < toks.length; k++) {
      final t = toks[k];
      if (k > 0 && paraBreak.hasMatch(src.substring(prevEnd, t.start))) {
        closePara();
      }
      prevEnd = t.end;
      tokens.add(Token(t.start + offset, t.end + offset, t.word, t.kept));
      if (lay != null && layout != null) layout!.add(lay[k]);
      if (t.kept) {
        final sentenceStart =
            words.isEmpty ||
            isSentenceEnd(words.last) ||
            wordPara.last != paragraphs.length;
        final d = wordDifficulty(t.word, sentenceStart: sentenceStart);
        _diff.add(d);
        _diffSum += d;
        tokenWord.add(words.length);
        wordToken.add(tokens.length - 1);
        wordPara.add(paragraphs.length);
        if (lay != null && boxes != null) {
          (pageIdx[lay[k].page] ??= []).add(words.length);
          boxes!.add(lay[k]);
        }
        words.add(t.word);
      } else {
        tokenWord.add(-1);
      }
    }
    closePara();
  }

  /// Add text at the end without touching position or playback (OCR pages).
  void _appendText(String chunk, List<WordBox> lay) {
    final sep = text.isEmpty ? '' : '\n\n';
    final toks = parseText(chunk);
    final ok = layout != null && lay.length == toks.length;
    if (!ok) {
      layout = boxes = null;
      pageIdx = {};
    }
    final offset = text.length + sep.length;
    text = text + sep + chunk;
    _addTokens(chunk, offset, toks, ok ? lay : null);
    contentVersion++;
    notifyListeners();
  }

  /// Load [t] into the reader from the start. Without [lay] the PDF is detached.
  bool _loadText(String t, {List<WordBox>? lay}) {
    pause(save: false);
    if (lay == null) _detachPdf();
    _setText(t, lay: lay);
    index.value = 0;
    finished = false;
    if (words.isEmpty) {
      _setStatus(
        'Nothing to read. Paste some text or open a PDF first.',
        error: true,
      );
      notifyListeners();
      return false;
    }
    final junk = tokens.length - words.length;
    _setStatus(
      '${words.length} words loaded${junk > 0 ? ' · $junk junk removed' : ''} · ${remainingText()}',
    );
    notifyListeners();
    _saveSoon();
    return true;
  }

  /// Text typed / pasted by the user. Cancels any OCR in progress.
  bool loadUserText(String t) {
    _cancelJobs();
    if (t == text && words.isNotEmpty) {
      // Same text (e.g. Start pressed again): keep the PDF, go back to the start.
      _setText(t, lay: layout == null ? null : List.of(layout!));
      index.value = 0;
      finished = false;
      notifyListeners();
      return true;
    }
    return _loadText(t);
  }

  void _cancelJobs() {
    _job++;
    if (ocr != null) {
      ocr = null;
      notifyListeners();
    }
  }

  // ======================= files / PDF =======================

  Future<void> openFile(String path, String name) async {
    _cancelJobs();
    final job = _job;
    try {
      if (name.toLowerCase().endsWith('.pdf')) {
        await _openPdf(path, job);
      } else {
        final t = await File(path).readAsString();
        if (job != _job) return;
        if (tokenize(t).isEmpty) {
          _setStatus('No text found in that file.', error: true);
          return;
        }
        _loadText(t);
      }
    } catch (e) {
      debugPrint('openFile: $e');
      if (job == _job) {
        ocr = null;
        if (layout == null) _detachPdf();
        _setStatus(
          e is String ? e : 'Could not read that file ($e).',
          error: true,
        );
        notifyListeners();
      }
    }
  }

  Future<void> _openPdf(String src, int job) async {
    _setStatus('Opening PDF…');
    final path = store.newPdfPath();
    await File(src).copy(path);
    final doc = await PdfDocument.openFile(path);
    final n = doc.pages.length;
    final sizes = <Size>[];
    final texts = <String>[];
    final lay = <WordBox>[];
    for (var p = 1; p <= n; p++) {
      if (job != _job) {
        doc.dispose();
        return;
      }
      if (p % 5 == 1) _setStatus('Reading PDF… page $p / $n');
      final page = doc.pages[p - 1];
      sizes.add(Size(page.width, page.height));
      final pt = await textLayerPage(page);
      texts.add(pt.text);
      lay.addAll(pt.boxes);
    }
    if (job != _job) {
      doc.dispose();
      return;
    }
    final t = texts.join('\n\n');
    final needsOcr = tokenize(t).isEmpty || looksGarbled(t);
    _attachPdf(doc, path, sizes, textLayer: !needsOcr);
    if (!needsOcr) {
      _loadText(t, lay: lay);
      return;
    }
    if (!Ocr.supported) {
      throw 'This PDF has no readable text and OCR only works on Android / iOS.';
    }
    pause(save: false);
    await _ocrProgressively(doc, job, 1);
  }

  void _attachPdf(
    PdfDocument doc,
    String path,
    List<Size> sizes, {
    required bool textLayer,
  }) {
    _detachPdf();
    pdf = doc;
    pdfPath = path;
    pageSizes = sizes;
    this.textLayer = textLayer;
    store.clearPdf(keep: path);
    notifyListeners();
  }

  void _detachPdf() {
    if (pdf == null) return;
    pdf!.dispose();
    pdf = null;
    pdfPath = null;
    pageSizes = [];
    layout = boxes = null;
    pageIdx = {};
    store.clearPdf();
    notifyListeners();
  }

  /// OCR pages from [from]; reading can start after the first few, the rest are
  /// appended while you read.
  Future<void> _ocrProgressively(PdfDocument doc, int job, int from) async {
    _ocr ??= Ocr(store.tmpDir);
    final n = doc.pages.length;
    var started = from > 1;
    final firstTexts = <String>[];
    final firstLay = <WordBox>[];
    if (started) {
      ocr = OcrProgress(from - 1, n);
      notifyListeners();
    } else {
      _setStatus('Text unreadable: running OCR…');
    }
    for (var p = from; p <= n; p++) {
      if (job != _job) return;
      if (!started) _setStatus('OCR: page $p / $n…');
      final pt = await _ocr!.page(doc.pages[p - 1]);
      if (job != _job || pdf != doc) return;
      if (!started) {
        firstTexts.add(pt.text);
        firstLay.addAll(pt.boxes);
        final t = firstTexts.join('\n\n');
        final hasWords = tokenize(t).isNotEmpty;
        if (p < n && (p < math.min(ocrFirstPages, n) || !hasWords)) continue;
        if (!hasWords) throw 'No text found in this PDF, even with OCR.';
        if (looksGarbled(t)) {
          throw 'Could not get readable text from this PDF, even with OCR.';
        }
        started = true;
        _loadText(t, lay: firstLay);
        if (p < n) {
          ocr = OcrProgress(p, n);
          _setStatus(
            '${words.length} words ready · Press Play. More pages are added while you read.',
          );
          notifyListeners();
        }
        continue;
      }
      _appendText(pt.text, pt.boxes);
      ocr?.page = p;
      _saveSoon();
    }
    if (ocr != null) {
      ocr = null;
      if (!playing) {
        _setStatus('OCR finished · $n pages · ${words.length} words');
      }
      notifyListeners();
    }
    _saveSoon();
  }

  // ======================= playback =======================

  String remainingText() {
    final left = words.length - index.value;
    final mins = left / wpm;
    if (mins < 1) return '~${math.max(1, (mins * 60).round())}s left';
    return '~${mins.round()} min left';
  }

  void _schedule() {
    _timer?.cancel();
    if (!playing || words.isEmpty) return;
    // Smooth speed changes: ease a quarter of the way to the new speed per word.
    if (opt('smooth')) {
      _effWpm += (wpm - _effWpm) * 0.25;
      if ((wpm - _effWpm).abs() < 3) _effWpm = wpm.toDouble();
    } else {
      _effWpm = wpm.toDouble();
    }
    final i = index.value;
    var ms = 60000 / _effWpm * timeFactor(i);
    if (isSplit(i)) ms /= 2; // each half of a long word
    ms = math.max(ms, 50); // never a flicker
    _timer = Timer(Duration(microseconds: (ms * 1000).round()), _tick);
  }

  bool get cameraOn => camera && hasBoxes;

  /// Words [i] and [i]+1 shown together ("de la")? Not in camera mode (the page shows single words).
  bool pairs(int i) =>
      opt('pair') &&
      !cameraOn &&
      i + 1 < words.length &&
      wordPara[i] == wordPara[i + 1] &&
      canPair(words[i], words[i + 1]);

  /// Word [i] shown in two parts?
  bool isSplit(int i) =>
      opt('split') &&
      !cameraOn &&
      i < words.length &&
      letterCount(words[i]) > splitLongerThan;

  /// What the reader shows now: the word, half of a long word, or a pair.
  String get displayWord {
    if (words.isEmpty) return '';
    final i = index.value.clamp(0, words.length - 1);
    final w = words[i];
    if (isSplit(i)) {
      final k = splitPoint(w);
      return part.value == 0 ? '${w.substring(0, k)}-' : w.substring(k);
    }
    if (pairs(i)) return '$w ${words[i + 1]}';
    return w;
  }

  bool _isHeading(int i) {
    final p = paragraphs.isEmpty
        ? null
        : paragraphs[wordPara[i].clamp(0, paragraphs.length - 1)];
    return p != null &&
        p.wordEnd - p.wordStart <= 8 &&
        !isSentenceEnd(words[p.wordEnd - 1]);
  }

  /// Reading time of word [i] alone, in "average words".
  double _own(int i) {
    var o = lengthTiming && words.isNotEmpty && i < _diff.length
        ? _diff[i] / (_diffSum / words.length)
        : 1.0;
    if (_isHeading(i)) o *= 1.3; // titles: slow down a little
    return o;
  }

  /// Time the unit starting at word [i] stays on screen, in "average words":
  /// its own reading time plus any extra pause (added, not multiplied, so a
  /// short word ending a sentence still gets the full pause).
  double timeFactor(int i) {
    final pair = pairs(i);
    final last = pair ? i + 1 : i;
    var f = pair ? _own(i) + _own(i + 1) * 0.6 : _own(i);
    if (punct) {
      f += math.max(pauseFor(i), pair ? pauseFor(i + 1) : 1) - 1;
      // A short breath every 4th sentence.
      if (opt('micro') &&
          isSentenceEnd(words[last]) &&
          (_sentences + 1) % 4 == 0) {
        f += 1.0;
      }
    }
    if (opt('warmup') && _warm > 0) f *= 1 + 0.6 * _warm / 10;
    return f;
  }

  /// Extra pause for word [i] (1 = none): punctuation, a big jump to the next
  /// word (table cell, column…) or the start of a paragraph, whichever is larger.
  double pauseFor(int i) {
    var m = delayMultiplier(words[i]);
    if (i > 0 && wordPara[i] != wordPara[i - 1]) {
      m = math.max(m, paragraphStartPause);
    }
    // Asides: a short pause before "(" / "—" and after ")".
    final w = words[i];
    if (w.endsWith(')') || w.endsWith(')»') || w.endsWith('),')) {
      m = math.max(m, 1.3);
    }
    if (i + 1 < words.length && RegExp(r'^[(—–]').hasMatch(words[i + 1])) {
      m = math.max(m, 1.3);
    }
    if (i + 1 < words.length) {
      final b = boxes;
      if (b != null && i + 1 < b.length) {
        final p = b[i].page;
        final size = p >= 1 && p <= pageSizes.length ? pageSizes[p - 1] : null;
        if (size != null && size.width > 0) {
          m = math.max(m, gapPause(b[i], b[i + 1], size.height / size.width));
        }
      } else {
        final t0 = tokens[wordToken[i]], t1 = tokens[wordToken[i + 1]];
        m = math.max(m, textGapPause(text.substring(t0.end, t1.start)));
      }
    }
    return m;
  }

  void _tick() {
    if (!playing) return;
    final i = index.value;
    // First half of a long word done: show the second half.
    if (isSplit(i) && part.value == 0) {
      part.value = 1;
      _schedule();
      return;
    }
    final next = i + (pairs(i) ? 2 : 1);
    if (next >= words.length) {
      if (ocr != null) {
        if (!waiting) {
          waiting = true;
          _setStatus('Waiting for the next page (OCR)…');
        }
        _timer = Timer(const Duration(milliseconds: 300), _tick);
        return;
      }
      _finish();
      return;
    }
    if (waiting) {
      waiting = false;
      _setStatus('');
    }
    if (isSentenceEnd(words[next - 1])) _sentences++;
    if (_warm > 0) _warm--;
    part.value = 0;
    index.value = next;
    _schedule();
  }

  void play() {
    if (words.isEmpty) return;
    if (finished || (index.value >= words.length - 1 && ocr == null)) {
      index.value = 0;
    } else if (_rewindPending && opt('rewind')) {
      // Resume a few words back to pick the thread up again.
      index.value = math.max(0, index.value - 4);
    }
    _rewindPending = false;
    part.value = 0;
    _warm = opt('warmup') ? 10 : 0;
    _effWpm = wpm.toDouble();
    _sentences = 0;
    finished = false;
    playing = true;
    _setStatus('');
    _wake(true);
    notifyListeners();
    _schedule();
  }

  void pause({bool save = true}) {
    final was = playing;
    if (was) _rewindPending = true;
    playing = false;
    waiting = false;
    _timer?.cancel();
    _wake(false);
    if (words.isNotEmpty && was) _setStatus('Paused · ${remainingText()}');
    notifyListeners();
    if (save) saveIndex();
  }

  void togglePlay() => playing ? pause() : play();

  void _finish() {
    playing = false;
    finished = true;
    _timer?.cancel();
    _wake(false);
    _setStatus('✓ Finished. Press Play or Restart to read again.');
    notifyListeners();
    saveIndex();
  }

  void restart() {
    if (words.isEmpty) return;
    finished = false;
    _rewindPending = false;
    part.value = 0;
    index.value = 0;
    if (playing) {
      _schedule();
    } else {
      _setStatus('Back to the start. Press Play.');
    }
  }

  void seek(int i) {
    if (words.isEmpty) return;
    _rewindPending = false; // you chose this position: start exactly here
    part.value = 0;
    index.value = i.clamp(0, words.length - 1);
    finished = false;
    if (playing) {
      _schedule();
    } else {
      _setStatus('Paused · ${remainingText()}');
    }
  }

  void step(int d) {
    if (playing) pause();
    seek(index.value + d);
  }

  void jumpSentence(int dir) {
    if (words.isEmpty) return;
    if (playing) pause();
    var i = index.value;
    if (dir < 0) {
      i--;
      while (i > 0 && !isSentenceEnd(words[i - 1])) {
        i--;
      }
      if (i == index.value - 1 && i > 0) {
        i--;
        while (i > 0 && !isSentenceEnd(words[i - 1])) {
          i--;
        }
      }
    } else {
      while (i < words.length - 1 && !isSentenceEnd(words[i])) {
        i++;
      }
      i++;
    }
    seek(i);
  }

  void _wake(bool on) {
    try {
      on ? WakelockPlus.enable() : WakelockPlus.disable();
    } catch (_) {
      /* not supported here */
    }
  }

  // ======================= settings =======================

  void setWpm(num v) {
    final n = v.round().clamp(wpmMin, wpmMax);
    if (n == wpm) return;
    wpm = n;
    if (playing) _schedule();
    notifyListeners();
    store.prefs.setInt('wpm', wpm);
  }

  void setPunct(bool v) {
    punct = v;
    if (playing) _schedule();
    notifyListeners();
    store.prefs.setBool('punct', v);
  }

  void setLengthTiming(bool v) {
    lengthTiming = v;
    if (playing) _schedule();
    notifyListeners();
    store.prefs.setBool('lengthTiming', v);
  }

  void setOpt(String k, bool v) {
    opts[k] = v;
    if (playing) _schedule();
    notifyListeners();
    store.prefs.setBool('opt_$k', v);
  }

  void setCamera(bool v) {
    camera = v;
    notifyListeners();
    store.prefs.setBool('camera', v);
  }

  static const camZoomMin = 0.4, camZoomMax = 3.0;

  void setCamZoom(double v) {
    camZoom = v.clamp(camZoomMin, camZoomMax);
    notifyListeners();
    store.prefs.setDouble('camZoom', camZoom);
  }

  void setView(String v) {
    view = v;
    notifyListeners();
    store.prefs.setString('view', v);
  }

  void _setStatus(String s, {bool error = false}) {
    status = s;
    statusError = error;
    notifyListeners();
  }

  // ======================= saving / resuming =======================

  void saveIndex() => store.prefs.setInt('index', index.value);

  /// Save text (+ PDF boxes) at most every 2 s.
  void _saveSoon() {
    _saveTimer ??= Timer(const Duration(seconds: 2), () {
      _saveTimer = null;
      saveNow();
    });
  }

  Future<void> saveNow() async {
    saveIndex();
    try {
      await store.saveText(text);
      final lay = layout;
      if (pdf != null && pdfPath != null && lay != null) {
        await store.saveLayout(
          text,
          SavedLayout(
            pdfPath: pdfPath!,
            sizes: [
              for (final s in pageSizes) [s.width, s.height],
            ],
            textLayer: textLayer,
            total: pageSizes.length,
            done: ocr?.page ?? pageSizes.length,
            boxes: lay,
          ),
        );
      }
    } catch (e) {
      debugPrint('save: $e');
    }
  }

  Future<void> restore() async {
    final p = store.prefs;
    wpm = (p.getInt('wpm') ?? 300).clamp(wpmMin, wpmMax);
    punct = p.getBool('punct') ?? true;
    camera = p.getBool('camera') ?? false;
    lengthTiming = p.getBool('lengthTiming') ?? true;
    for (final k in optionDefaults.keys) {
      opts[k] = p.getBool('opt_$k') ?? optionDefaults[k]!;
    }
    camZoom = (p.getDouble('camZoom') ?? 1.0).clamp(camZoomMin, camZoomMax);
    view = p.getString('view') ?? 'pdf';
    final t = await store.loadText();
    if (t == null || t.isEmpty) {
      notifyListeners();
      return;
    }
    final saved = await store.loadLayout(t);
    PdfDocument? doc;
    if (saved != null) {
      try {
        doc = await PdfDocument.openFile(saved.pdfPath);
      } catch (_) {
        doc = null;
      }
    }
    if (doc != null && saved != null) {
      pdf = doc;
      pdfPath = saved.pdfPath;
      pageSizes = [for (final s in saved.sizes) Size(s[0], s[1])];
      textLayer = saved.textLayer;
      _setText(t, lay: saved.boxes);
    } else {
      _setText(t);
    }
    index.value = (p.getInt('index') ?? 0).clamp(
      0,
      math.max(0, words.length - 1),
    );
    final from =
        (doc != null &&
            saved != null &&
            saved.done < saved.total &&
            Ocr.supported)
        ? saved.done + 1
        : 0;
    _setStatus(
      'Resumed at word ${index.value + 1}. Press Play.'
      '${from > 0 ? ' OCR continues from page $from.' : ''}',
    );
    notifyListeners();
    if (from > 0) {
      final job = ++_job;
      final d = doc!;
      () async {
        try {
          await _ocrProgressively(d, job, from);
        } catch (e) {
          if (job == _job) {
            ocr = null;
            _setStatus(e is String ? e : 'OCR stopped ($e).', error: true);
          }
        }
      }();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _saveTimer?.cancel();
    _ocr?.dispose();
    pdf?.dispose();
    index.dispose();
    part.dispose();
    super.dispose();
  }
}
