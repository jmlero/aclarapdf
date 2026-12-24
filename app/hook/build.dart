import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Compiles the engine and bundles it with the pinned PDFium library.
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;

  final code = input.config.code;
  final windows = code.targetOS == OS.windows;
  final platform = _pdfiumPlatform(code);
  final repository = input.packageRoot.resolve('../');
  final fetchScript = repository.resolve('scripts/fetch_pdfium.py');
  final fetch = await Process.run(Platform.isWindows ? 'python' : 'python3', [
    fetchScript.toFilePath(),
    platform,
  ]);
  if (fetch.exitCode != 0) {
    throw Exception('fetch_pdfium.py failed:\n${fetch.stdout}${fetch.stderr}');
  }

  final pdfium = repository.resolve('third_party/pdfium/$platform/');
  final library = pdfium.resolve(
    windows ? 'bin/pdfium.dll' : 'lib/${code.targetOS.dylibFileName('pdfium')}',
  );
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'pdfium',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
  output.dependencies.addAll([fetchScript, library]);

  await CBuilder.library(
    name: 'aclarapdf_c',
    assetName: 'engine/bindings.dart',
    language: Language.cpp,
    std: 'c++20',
    sources: ['../engine/src/engine.cpp', '../engine/src/c_api.cpp'],
    includes: ['../engine/include', pdfium.resolve('include').toFilePath()],
    libraries: [windows ? 'pdfium.dll' : 'pdfium'],
    libraryDirectories: [pdfium.resolve('lib').toFilePath()],
    defines: {
      'ACLARAPDF_BUILD': null,
      if (windows) 'NOMINMAX': null,
    },
    flags: [if (!windows) '-fvisibility=hidden'],
  ).run(input: input, output: output);
  output.dependencies.addAll([
    repository.resolve('engine/include/aclarapdf/engine.h'),
    repository.resolve('engine/include/aclarapdf/c_api.h'),
  ]);
});

String _pdfiumPlatform(CodeConfig code) {
  final cpu = code.targetArchitecture == Architecture.arm64 ? 'arm64' : 'x64';
  return switch (code.targetOS) {
    OS.macOS => 'mac-$cpu',
    OS.linux => 'linux-$cpu',
    OS.windows => 'win-$cpu',
    OS.android => 'android-$cpu',
    OS.iOS => code.iOS.targetSdk == IOSSdk.iPhoneOS ? 'ios-device-$cpu' : 'ios-simulator-$cpu',
    final os => throw UnsupportedError('No PDFium build for $os'),
  };
}
