# AclaraPDF app

The Flutter reader. See the [main README](../README.md).

```sh
flutter test              # runs with the real engine
flutter run -d macos      # needs the full Xcode
```

`hook/build.dart` compiles the engine and bundles PDFium, so there is no separate native build step.
