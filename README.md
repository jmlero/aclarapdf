# AclaraPDF

An open source, fast PDF reader for macOS, Linux, Windows, Android and iPhone.

It is built on [PDFium](https://pdfium.googlesource.com/pdfium/), the PDF engine used in Chrome.

## Status

Early. The Flutter app opens files, scrolls, zooms and searches in tests with the real engine. It has not been run as a finished Mac app yet.

| Works | Not started |
| :--- | :--- |
| Scrolling, zoom and page navigation | Selecting and copying text |
| Search with highlighted matches | Filling in forms |
| Annotations and form field values | Outline, links and thumbnails |
| Password protected files | Linux, Windows, Android and iPhone apps |

PDF JavaScript and XFA forms are left out on purpose.

## App

You need Flutter 3.50 or newer. Running on a Mac also needs the full Xcode.

```sh
cd app
flutter test
flutter run -d macos
```

## Engine and command line tool

You need CMake 3.21+, Python 3 and a C++20 compiler. The first run downloads a pinned PDFium build and checks its SHA-256.

```sh
cmake -S . -B build
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
```

```sh
build/aclarapdf info   file.pdf
build/aclarapdf render file.pdf 1 2 page.ppm   # page 1, 2 pixels per point
build/aclarapdf text   file.pdf 1
build/aclarapdf find   file.pdf "some words"
build/aclarapdf bench  file.pdf                # time and memory
```

Set `ACLARAPDF_PASSWORD` to open a protected file.

## License

Apache 2.0, see [LICENSE](LICENSE). Bundled libraries are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
