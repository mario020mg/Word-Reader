# AGENTS.md

## Layout

- `index.html`: markup for the reader area, progress bar, controls and the right panel (textarea, text view `#doc`, PDF view `#pdf`, PDF/Text switch). Loads pdf.js from a CDN and `app.js` (both `defer`).
- `style.css`: dark theme, CSS variables in `:root`. Two-column grid (reader left, sticky full-height text panel right) that stacks below 900px, plus a small-screen media query at 480px.
- `app.js`: all the logic in one plain classic script, with no modules and no dependencies.
  - Text parsing: `parseText` returns tokens with source offsets and a `kept` flag. `cleanWord` strips runs of 4+ identical characters, and runs of 4+ identical words (case-insensitive) are dropped. `setText` builds `state.words` from the kept tokens plus the document view.
  - Document view (`#doc`, right panel): original text with `white-space: pre-wrap`. Kept words are `span.w[data-i]` (click to seek) and dropped ones are `span.junk`. `highlightDoc` marks the current word and scrolls only the panel. The mark is a separate `.doc-mark` box, a sibling of the text block, moved with `transform`. Never style the current word's span itself (a background on an inline span relayouts the whole text, ~50 ms per word on long texts). `#doc` and `.reader` use `contain: strict` for the same reason. The right panel shows one of the textarea, `#doc` or `#pdf`, chosen by `showPanel('edit' | 'text' | 'pdf')`. `state.view` remembers PDF vs Text.
  - PDF view (`#pdf`): one `.pdf-page` placeholder per page (CSS `aspect-ratio`). An `IntersectionObserver` (±1 screen) decides which pages to draw. `pumpRender` draws at most 2 at a time, nearest first, and pages are freed when they leave the zone. The current word is marked by `.pdf-mark` boxes placed in % of the page (`placeBox`), so they're correct at any width. `pdfWordAt` maps clicks and hover to the nearest word box on the page.
  - Word boxes: `state.layout` has one `{ p, r: [[x0,y0,x1,y1]…] }` entry (page fractions) per `\S+` token of `loadedText`. `state.boxes` holds the same objects, one per kept word, and `state.pageIdx` / `state.pageRange` index them by page. Text-layer PDFs: `textLayerWords` splits pdf.js items into words. Glyph widths start as a generic-font estimate; `refinePage` recomputes them with the PDF's own fonts (`loadedFonts`) once a page is drawn, giving the leftover width to spaces so justified lines are exact. OCR: `ocrWords` uses Tesseract word bboxes. `layoutPage` reflows lines into paragraphs (`reflowLines`, whitespace only) and joins hyphenated words (two rects). Words never contain whitespace, so the tokens line up 1:1 with the layout. Keep it that way.
  - Camera mode (`state.camera`, `#cam` inside `.reader`): the current PDF page is drawn zoomed (`renderCamPage`, typical word box ≈ 30% of the reader height, canvas capped at `CAM_MAX_PIXELS`). `renderCam` only sets a `translate` on the page so the word's focus letter (`focusFraction`) lands on the box centre (`cam.cx/cy`), and sizes the `.cam-spot` spotlight. The current and next pages are cached (`camEnsure` / `camEvict`). If the page isn't ready or the word has no box, `renderCurrent` falls back to `renderWord`. The toggle (`#camWrap`, key C) only shows when word boxes exist.
  - Pure helpers: `tokenize`, `orpIndex` (focus letter at ~35% of the letters, ignoring leading and trailing punctuation), `delayMultiplier`, `clampWpm`, plus the reading-tweak rules ported from `app/lib/core/text.dart` / `layout.dart`: `wordDifficulty`, `COMMON_WORDS`, `canPair`, `splitPoint`, `gapPause`. Keep them in step with the app.
  - Rendering: `renderWord(displayWord())` splits the shown unit (a word, half of a long word, or a pair of tiny words) into before / focus / after spans; with `state.phrase` the dimmed words of the same paragraph are added on each side (`setSide`). `fitFont` shrinks the font with canvas `measureText` when a word would overflow. It uses metrics cached by `refreshBaseFont` (on load and resize), so it doesn't read layout on every word.
  - Playback: a `setTimeout` chain (`schedule` → `tick`). The delay is `60000 / effWpm × timeFactor(i) / paceFactor()`, read on every tick (`paceFactor` = the average `timeFactor` over the whole text, cached, so the chosen WPM is the real overall speed; the native app doesn't do this division yet): the word's own time (`ownTime`: `wordDifficulty` averaged over the text, titles ×1.3) plus the extra pause (`pauseFor`: punctuation, paragraph start, brackets, PDF / pasted-table gaps), short breaths, warm-up. Options live in `state.opts` (`OPTION_DEFAULTS`, checkboxes `#opt-<key>` in the "Reading options" `<details>`). `state.part` is the half of a split word; `tick` advances 2 for a pair. Changing WPM reschedules without touching `state.index`.
  - PDF loading: `openPdf` → `readPdf` (pdf.js text layer). If that is empty or `looksGarbled` (over 60% of tokens lack two consecutive letters), `ocrPdf` renders each page to a canvas and runs Tesseract.js (`spa+eng`), calling back per page. `ocrProgressively` starts reading after `OCR_FIRST_PAGES` (3) pages and adds the rest with `appendText` (no change to index or playback). `state.ocr` is `{page, total}` while pages are still coming. When playback catches up it waits (`state.waiting`) instead of finishing. Loading other text, or editing the textarea, calls `stopOcr`. Tesseract is lazy-loaded from jsDelivr by `loadTesseract` only when needed. `fileJob` is bumped per file so a newer file cancels a running OCR.
  - Persistence: `localStorage` key `word-reader-v1` (wpm, punctuation toggle, phrase, reading options, text, index, view, camera). The PDF is kept in IndexedDB (`word-reader` / `kv`): `pdf` = `{ name, bytes }` and `layout` = `{ text, layout, sizes, textLayer, total, done }`. `schedulePdfSave` throttles writes to one every 1.5 s. `restorePdf` re-attaches the PDF on startup if its text matches, and resumes the OCR from page `done + 1`. `detachPdf` (text edited / other file) deletes both.

  - Opened by another app: `index.html?pdf=<url>` (or `?text=<url>`) `&name=&channel=&id=` fetches the file and loads it with `handleFile` instead of `restorePdf` (`openLinked`). `reportReading` (called from `renderProgress` and `finish`) counts words shown during playback in forward steps of at most `LINK_MAX_STEP` (slider jumps don't count), keeps the count in `localStorage` `word-reader-read-<channel>-<id>`, and every 2 s posts `{ id, pct, read, total, finished }` on the BroadcastChannel and to `window.parent` (same origin). studiaprro serves this folder at `/reader` and requires the reading before the questions. Without the parameters none of it runs.
- `app/`: the native app (Flutter: Android, iOS, Linux), same features plus the reading tweaks. Dart code in `app/lib`:
  - `core/text.dart`: pure text rules (tokens and junk, `orpIndex`, pauses, `wordDifficulty`, `commonWords`, `canPair`, `splitPoint`, `looksGarbled`).
  - `core/layout.dart`: `WordBox` (page + rects in page fractions + exact `focus` letter box), `layoutPage` (reflow + hyphen joins), `gapPause` (table / column jumps).
  - `core/pdf_source.dart`: words with exact per-character boxes from pdfrx (PDFium) and on-device OCR with ML Kit (Android / iOS only).
  - `core/reader.dart`: `ReaderController`, all state and playback. `index` / `part` are separate notifiers so a new word only rebuilds the widgets that show it. Timing: `timeFactor` = word's own time (`wordDifficulty`, averaged) + extra pauses (`pauseFor`); options live in `opts` (`optionDefaults`).
  - `core/store.dart`: settings in SharedPreferences, text / PDF / boxes as files in the app's support folder.
  - `ui/`: `home.dart` (layout, wide ≥ 900 dp side by side), `word_display.dart` (ORP word + dimmed phrase context), `camera_view.dart` (page moved under the centre line, low-res page + sharp tiles, pinch zoom, red focus letter, current-line bands), `pdf_panel.dart`, `text_panel.dart`, `options_sheet.dart`.

## Run

Open `index.html` in a browser. There's no build, server or package install.
The project Run button runs `xdg-open index.html`.

The app: `cd app && flutter run` (Android device or `-d linux`). Release APK for phones: `flutter build apk --release --split-per-abi --target-platform android-arm64`.

## Conventions

- Keep it build-free: vanilla HTML/CSS/JS, no frameworks, no bundler.
- ORP alignment depends on `.display` being a `minmax(0, 1fr) auto minmax(0, 1fr)` grid. The equal side columns keep the focus letter's centre on the box centre; the `minmax(0, …)` stops long phrase text from widening one side. Don't change it to flex or plain `1fr`.
- The reader box has a fixed height and must never resize when the word changes.
- Keyboard shortcuts are ignored while the textarea or the number input has focus.
- Test at a 360px viewport width as well as on desktop.
- Moving the PDF marks must stay cheap: they live inside the page div (`contain: layout paint`), and nothing restyles the canvases or the text per word.

<!-- ai_pipeline:start -- kept up to date by ai_pipeline; edit outside this block -->
## Verifying your work

The web app has no automated tests; check it in a browser (desktop and 360px wide).

The app has tests (run from `app/`):
- `flutter test test/core_test.dart`: unit tests of the text, timing and layout rules.
- `xvfb-run -a flutter test integration_test/app_test.dart -d linux`: drives the real app with a test PDF at `app/build/testpdf/doc.pdf` (generate it by printing `app/build/testpdf/doc.html` to PDF with headless Chrome) and saves screenshots of each step to `app/build/shots/`. OCR can't run on Linux; it's only checkable on a phone.

## Shared notes

- `DECISIONS.txt` lists this project's design decisions, oldest first. Read it before changing how something works or looks, keep to it, and add new decisions as a line at its end.
- Keep this file current: when a change alters how to set up, run or test the project, its layout or its conventions, update the matching section outside this block.
<!-- ai_pipeline:end -->
