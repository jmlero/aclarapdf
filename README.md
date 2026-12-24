# AclaraPDF

An open source, fast PDF reader for macOS, Linux, Windows, Android and iPhone.

It is built on [PDFium](https://pdfium.googlesource.com/pdfium/), the PDF engine used in Chrome.

## Status

Early. There is an engine layer and a command line tool. There is no app yet.

| Works | Not started |
| :--- | :--- |
| Drawing pages and tiles, with cancelling | The reader app on every platform |
| Annotations and form field values | Filling in forms |
| Text and search with match positions | Selecting and copying text |
| Password protected files | Builds for Android and iPhone |

PDF JavaScript and XFA forms are left out on purpose.

## Build

You need CMake 3.21+, Python 3 and a C++20 compiler. The first run downloads a pinned PDFium build and checks its SHA-256.

```sh
cmake -S . -B build
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
```

## Command line tool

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
