import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/reader.dart';
import 'camera_view.dart';
import 'options_sheet.dart';
import 'pdf_panel.dart';
import 'text_panel.dart';
import 'theme.dart';
import 'word_display.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.reader});
  final ReaderController reader;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _edit = TextEditingController();
  bool _editing = false;
  late final AppLifecycleListener _life;

  ReaderController get r => widget.reader;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onHide: r.saveNow, onPause: r.saveNow);
  }

  @override
  void dispose() {
    _life.dispose();
    _edit.dispose();
    super.dispose();
  }

  String get _panel {
    if (_editing || r.words.isEmpty) return 'edit';
    return r.pdf != null && r.view == 'pdf' ? 'pdf' : 'text';
  }

  Future<void> _open() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'txt'],
    );
    if (files.isEmpty) return;
    final f = files.single;
    if (f.path == null) return;
    setState(() => _editing = false);
    await r.openFile(f.path!, f.name);
  }

  void _setPanel(String v) {
    if (v == 'edit') {
      r.pause();
      _edit.text = r.text;
      setState(() => _editing = true);
      return;
    }
    if (_editing && _edit.text != r.text) {
      r.loadUserText(_edit.text); // edited: reload (drops the PDF)
    }
    setState(() => _editing = false);
    r.setView(v);
  }

  void _start() {
    if (r.loadUserText(_edit.text)) {
      setState(() => _editing = false);
      r.play();
    }
  }

  Future<void> _askWpm() async {
    final ctl = TextEditingController(text: '${r.wpm}');
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Words per minute'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(helperText: '$wpmMin – $wpmMax'),
          onSubmitted: (s) => Navigator.pop(context, int.tryParse(s)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, int.tryParse(ctl.text)),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (v != null) r.setWpm(v);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.space:
        if (e is KeyDownEvent) r.togglePlay();
      case LogicalKeyboardKey.arrowLeft:
        shift ? r.jumpSentence(-1) : r.step(-1);
      case LogicalKeyboardKey.arrowRight:
        shift ? r.jumpSentence(1) : r.step(1);
      case LogicalKeyboardKey.arrowUp:
        r.setWpm(r.wpm + 25);
      case LogicalKeyboardKey.arrowDown:
        r.setWpm(r.wpm - 25);
      case LogicalKeyboardKey.keyC:
        if (r.hasBoxes && e is KeyDownEvent) r.setCamera(!r.camera);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'WORD READER',
            style: TextStyle(
              color: C.muted,
              fontSize: 17,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w600,
            ),
          ),
          actions: [
            IconButton(
              onPressed: () => showReadingOptions(context, r),
              tooltip: 'Reading options',
              icon: const Icon(Icons.tune),
            ),
            IconButton(
              onPressed: _open,
              tooltip: 'Open PDF / TXT',
              icon: const Icon(Icons.folder_open_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: r,
            builder: (context, _) => LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= 900;
                final left = _ReaderColumn(
                  reader: r,
                  wide: wide,
                  onWpmTap: _askWpm,
                );
                final panel = _buildPanel();
                if (wide) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: SingleChildScrollView(child: left)),
                        const SizedBox(width: 20),
                        Expanded(child: panel),
                      ],
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(
                    children: [
                      left,
                      const SizedBox(height: 10),
                      Expanded(child: panel),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    final mode = _panel;
    final head = Row(
      children: [
        Expanded(
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              if (r.pdf != null)
                const ButtonSegment(
                  value: 'pdf',
                  label: Text('PDF'),
                  icon: Icon(Icons.picture_as_pdf, size: 18),
                ),
              const ButtonSegment(
                value: 'text',
                label: Text('Text'),
                icon: Icon(Icons.notes, size: 18),
              ),
              const ButtonSegment(
                value: 'edit',
                label: Text('Edit'),
                icon: Icon(Icons.edit_outlined, size: 18),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => _setPanel(s.first),
          ),
        ),
      ],
    );
    final Widget body;
    switch (mode) {
      case 'pdf':
        body = PdfPanel(reader: r);
      case 'text':
        body = TextPanel(reader: r);
      default:
        body = Column(
          children: [
            Expanded(
              child: TextField(
                controller: _edit,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  color: C.text,
                  fontSize: 15,
                  height: 1.45,
                ),
                decoration: InputDecoration(
                  hintText: 'Paste the text you want to read here…',
                  filled: true,
                  fillColor: C.panel,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _open,
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('Open PDF / TXT'),
                ),
                const Spacer(),
                FilledButton(onPressed: _start, child: const Text('Start')),
              ],
            ),
          ],
        );
    }
    return Column(
      children: [
        head,
        const SizedBox(height: 8),
        Expanded(child: body),
      ],
    );
  }
}

/// Reader box, progress and controls.
class _ReaderColumn extends StatelessWidget {
  const _ReaderColumn({
    required this.reader,
    required this.wide,
    required this.onWpmTap,
  });
  final ReaderController reader;
  final bool wide;
  final VoidCallback onWpmTap;

  @override
  Widget build(BuildContext context) {
    final r = reader;
    final boxH = wide ? 200.0 : 170.0;
    final font = wide ? 56.0 : 40.0;
    final cam = r.camera && r.hasBoxes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ---- reader box (fixed size: never resizes when the word changes)
        Container(
          height: boxH,
          decoration: panelBox(),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, c) {
              final cx = c.maxWidth / 2, cy = c.maxHeight / 2;
              return Stack(
                children: [
                  Positioned.fill(
                    child: cam
                        // Inset + clip so the page never shows under the rounded border.
                        ? Padding(
                            padding: const EdgeInsets.all(1),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(11),
                              child: CameraView(reader: r, fontSize: font),
                            ),
                          )
                        : Center(
                            child: SizedBox(
                              height: 80,
                              child: WordDisplay(reader: r, fontSize: font),
                            ),
                          ),
                  ),
                  // Guides above / below the word line; shorter on phones so they clear the status line.
                  Positioned(
                    left: cx - 1,
                    top: cy - 40 - (wide ? 22 : 14),
                    width: 2,
                    height: wide ? 22 : 14,
                    child: const _Guide(),
                  ),
                  Positioned(
                    left: cx - 1,
                    top: cy + 40,
                    width: 2,
                    height: wide ? 22 : 14,
                    child: const _Guide(),
                  ),
                  if (r.status.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      // Touches pass through to the camera view (pinch to zoom).
                      child: IgnorePointer(
                        child: Container(
                          color: cam ? C.bg.withValues(alpha: 0.78) : null,
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                          child: Text(
                            r.status,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: r.statusError
                                  ? const Color(0xffffb84d)
                                  : C.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        // ---- progress
        ValueListenableBuilder<int>(
          valueListenable: r.index,
          builder: (context, i, _) {
            final n = r.words.length;
            final ocr = r.ocr == null
                ? ''
                : ' · OCR ${r.ocr!.page}/${r.ocr!.total}';
            return Row(
              children: [
                Expanded(
                  child: Slider(
                    value: n == 0
                        ? 0
                        : i.toDouble().clamp(0, (n - 1).toDouble()),
                    max: n <= 1 ? 1 : (n - 1).toDouble(),
                    onChanged: n == 0 ? null : (v) => r.seek(v.round()),
                  ),
                ),
                Text(
                  '${n == 0 ? 0 : i + 1} / $n$ocr',
                  style: const TextStyle(
                    color: C.muted,
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          },
        ),
        // ---- controls
        Container(
          decoration: panelBox(),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.outlined(
                    onPressed: () => r.step(-1),
                    tooltip: 'Back one word',
                    icon: const Icon(Icons.skip_previous),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: r.words.isEmpty ? null : r.togglePlay,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(120, 44),
                    ),
                    icon: Icon(r.playing ? Icons.pause : Icons.play_arrow),
                    label: Text(
                      r.playing ? 'Pause' : 'Play',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    onPressed: () => r.step(1),
                    tooltip: 'Forward one word',
                    icon: const Icon(Icons.skip_next),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    onPressed: r.restart,
                    tooltip: 'Restart',
                    icon: const Icon(Icons.replay),
                  ),
                ],
              ),
              Row(
                children: [
                  const Text('Speed', style: TextStyle(color: C.muted)),
                  Expanded(
                    child: Slider(
                      value: r.wpm.clamp(100, 1500).toDouble(),
                      min: 100,
                      max: 1500,
                      divisions: 140,
                      onChanged: (v) => r.setWpm(v),
                    ),
                  ),
                  TextButton(
                    onPressed: onWpmTap,
                    child: Text(
                      '${r.wpm} WPM',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              if (r.hasBoxes)
                _Check(
                  label: 'Read on the PDF page (the page moves, the word stays centred)',
                  value: r.camera,
                  onChanged: r.setCamera,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Guide extends StatelessWidget {
  const _Guide();
  @override
  Widget build(BuildContext context) =>
      const IgnorePointer(child: ColoredBox(color: Color(0xb3ff4d4d)));
}

class _Check extends StatelessWidget {
  const _Check({
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: [
          Checkbox(
            value: value,
            onChanged: (v) => onChanged(v ?? false),
            visualDensity: VisualDensity.compact,
          ),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: C.muted, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}
