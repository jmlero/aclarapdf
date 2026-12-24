# AGENTS.md

AclaraPDF is an open source PDF reader for macOS, Linux, Windows, Android and iPhone, built on PDFium. Speed on real PDFs is the main goal.

## Layout

- `engine/`: our C++20 layer over PDFium. The public headers are `include/aclarapdf/engine.h` and its C version, `c_api.h`, which the Flutter app uses. Keep both, and `app/lib/engine/bindings.dart`, in step.
- `app/`: the Flutter app for all platforms. `hook/build.dart` builds the engine into it.
  - `lib/engine/`: C bindings, and `document.dart`, which runs PDFium in one worker isolate per file with a priority queue.
  - `lib/viewer/`: layout and scrolling, tile cache, search and painting.
- `cli/`: command line tool, also used for timing (`bench`).
- `tests/`: tests for both headers. They write their own sample PDFs.
- `scripts/fetch_pdfium.py`: downloads the pinned PDFium build into `third_party/pdfium/` (gitignored).

Build and test commands are in `README.md`. Keep the build free of warnings. For the app, run `dart analyze` and `flutter test` in `app/`. Set `ACLARAPDF_SCREENSHOTS=<folder>` to save screenshots from the tests.

## Rules

1. **Licenses:** only add code with a clear permissive license (Apache, BSD, MIT or similar). No GPL, LGPL or AGPL. If a license is unclear, do not use it. Update `THIRD_PARTY_NOTICES.md` with every new dependency.
2. **No PDFium types in `engine.h`.** Apps must not call PDFium directly, so that the engine can be replaced.
3. **PDFium is not thread safe.** Hold the lock from `lock_pdfium()` around every PDFium call. Create state objects before taking the lock, because their destructors take it too.
4. **Keep PDFium builds without V8 and XFA.**
5. **Update PDFium often** for security fixes: change `RELEASE` and all checksums in `scripts/fetch_pdfium.py`, and the release in `THIRD_PARTY_NOTICES.md`.
6. **Measure before optimizing**, with `aclarapdf bench` in a Release build.

## Known PDFium behavior

- Small letters crossing the left edge of a bitmap are drawn wrong. `Page::render` draws 64 extra pixels on the left to hide it.
- Images and patterns can still differ slightly between a tile and the whole page.
- `FPDF_ANNOT` does not draw form fields. `FPDF_FFLDraw` does.
