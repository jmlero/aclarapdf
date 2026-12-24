# Third-party notices

AclaraPDF uses a prebuilt PDFium library from [bblanchon/pdfium-binaries](https://github.com/bblanchon/pdfium-binaries), release `chromium/8230`, built without V8 and XFA.

This file is a summary. **Every app we release must include the full license texts**: `LICENSE` and the whole `licenses/` folder from the PDFium package (in `third_party/pdfium/<platform>/` after a build), plus the libc++ license below.

| Component | License file in `licenses/` |
| :--- | :--- |
| PDFium | `pdfium.txt` |
| Abseil | `abseil.txt` |
| Anti-Grain Geometry 2.3 | `agg23.txt` |
| Brotli | `brotli.txt` |
| dragonbox | `dragonbox-Apache2-LLVM.txt`, `dragonbox-Boost.txt` |
| fast_float | `fast_float.txt` |
| FreeType | `freetype.txt` |
| HarfBuzz | `harfbuzz.txt` |
| Highway | `highway.txt` |
| ICU | `icu.txt` |
| Little CMS | `lcms.txt` |
| libjpeg-turbo | `libjpeg_turbo.md`, `libjpeg_turbo.ijg` |
| libyuv | `libyuv.txt` |
| LLVM libc | `llvm-libc.txt` |
| OpenJPEG | `libopenjpeg.txt` |
| Rust standard library | `rust-library.html` |
| simdutf | `simdutf.txt` |
| zlib | `zlib.txt` |
| pdfium-binaries (packaging) | `LICENSE` in the package root |

## Required credits

These must appear in the app or its documentation:

- This software is based in part on the work of the Independent JPEG Group.
- Portions of this software are copyright The FreeType Project (https://www.freetype.org). All rights reserved.

## Missing from the package

The Mac library also contains LLVM **libc++** (Apache 2.0 with LLVM Exceptions), but the package has no license file for it. Add https://github.com/llvm/llvm-project/blob/main/libcxx/LICENSE.TXT to each release. The other platforms have not been checked.

## Flutter app

The app uses Flutter and the packages `ffi`, `file_selector` and `material_ui`, plus build tools that are not shipped. Flutter collects their license texts for its built-in license page. That page still has to be added to the app, together with the PDFium texts above.
