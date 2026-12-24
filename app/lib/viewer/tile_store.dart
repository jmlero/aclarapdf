import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../engine/document.dart';
import 'view_controller.dart';

/// Decides which parts of which pages to draw, and keeps the results.
///
/// Every page near the screen gets a small preview of the whole page first.
/// Sharp tiles then cover the visible part. Work that scrolls away is cancelled.
class TileStore extends ChangeNotifier {
  TileStore(this._document, this._view) {
    _view.addListener(update);
  }

  static const tileSize = 512;
  static const previewSide = 320;
  static const maxBytes = 256 * 1024 * 1024;
  static const _zoomSettle = Duration(milliseconds: 80);

  final PdfDocument _document;
  final PdfViewController _view;
  final _images = <TileKey, ui.Image>{}; // least recently used first
  final _jobs = <TileKey, PdfJob<ui.Image>>{};
  final _failed = <TileKey>{};
  int _bytes = 0;
  double _pixelRatio = 1;
  double _scale = 0;
  Timer? _settle;
  bool _disposed = false;

  /// Pixels per point of the sharp tiles.
  double get scale => _scale;
  double get pixelRatio => _pixelRatio;

  @visibleForTesting
  bool get isIdle => _jobs.isEmpty && !(_settle?.isActive ?? false);
  @visibleForTesting
  int get bytes => _bytes;

  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    update();
  }

  /// The size of the page in pixels, rounded the same way as in the engine.
  static (int, int) pagePixels(ui.Size size, double scale) =>
      (max(1, (size.width * scale).round()), max(1, (size.height * scale).round()));

  TileKey previewKey(int page) {
    final size = _view.pageSizes[page];
    final scale = previewSide / max(1.0, size.longestSide);
    final (width, height) = pagePixels(size, scale);
    return (page: page, scale: scale, x: 0, y: 0, width: width, height: height);
  }

  /// The cached image, or null if it is not ready.
  ui.Image? image(TileKey key) {
    final image = _images.remove(key);
    if (image != null) _images[key] = image;
    return image;
  }

  /// Sharp tiles of [page] at other zoom levels, to show until the new ones are ready.
  Iterable<(TileKey, ui.Image)> otherTiles(int page) sync* {
    final preview = previewKey(page);
    for (final MapEntry(:key, :value) in _images.entries) {
      if (key.page == page && key.scale != _scale && key != preview) yield (key, value);
    }
  }

  /// Tiles of [page] at the current scale that cover the screen, grown by [margin] pixels.
  Iterable<TileKey> tiles(int page, {double margin = 0}) sync* {
    final onScreen = _view.pageOnScreen(page);
    final shown = onScreen.intersect((ui.Offset.zero & _view.viewport).inflate(margin));
    if (shown.isEmpty || _scale <= 0) return;
    final (width, height) = pagePixels(_view.pageSizes[page], _scale);
    final toX = width / onScreen.width, toY = height / onScreen.height;
    final firstX = ((shown.left - onScreen.left) * toX) ~/ tileSize;
    final firstY = ((shown.top - onScreen.top) * toY) ~/ tileSize;
    final endX = min(width, ((shown.right - onScreen.left) * toX).ceil());
    final endY = min(height, ((shown.bottom - onScreen.top) * toY).ceil());
    for (var y = firstY * tileSize; y < endY; y += tileSize) {
      for (var x = firstX * tileSize; x < endX; x += tileSize) {
        yield (
          page: page,
          scale: _scale,
          x: x,
          y: y,
          width: min(tileSize, width - x),
          height: min(tileSize, height - y),
        );
      }
    }
  }

  void update() {
    if (_disposed || _view.viewport.isEmpty) return;
    final wanted = _view.zoom * _pixelRatio;
    if (_scale == 0) {
      _scale = wanted;
    } else if (wanted != _scale) {
      // During a zoom, stretch what we have. Draw again when it stops.
      _settle?.cancel();
      _settle = Timer(_zoomSettle, () {
        _scale = _view.zoom * _pixelRatio;
        _failed.removeWhere((key) => key.scale != _scale);
        update();
        notifyListeners();
      });
    }

    final (first, last) = _view.visiblePages;
    final needed = <TileKey, Priority>{};
    for (var page = first; page <= last; page++) {
      needed[previewKey(page)] = Priority.preview;
    }
    if (wanted == _scale) {
      for (var page = first; page <= last; page++) {
        for (final key in tiles(page)) {
          needed[key] = Priority.visible;
        }
      }
      final ahead = _view.viewport.height / 2;
      for (var page = max(0, first - 1); page <= min(last + 1, _view.pageSizes.length - 1); page++) {
        for (final key in tiles(page, margin: ahead)) {
          needed.putIfAbsent(key, () => Priority.prefetch);
        }
      }
    }
    for (final page in [last + 1, last + 2, first - 1]) {
      if (page >= 0 && page < _view.pageSizes.length) {
        needed.putIfAbsent(previewKey(page), () => Priority.prefetch);
      }
    }

    for (final key in _jobs.keys.toList()) {
      if (!needed.containsKey(key)) _jobs.remove(key)!.cancel();
    }
    // A blank page is worse than a blurry one: while a visible page has no
    // preview yet, its preview goes first.
    needed.forEach((key, priority) {
      if (_images.containsKey(key) || _jobs.containsKey(key) || _failed.contains(key)) return;
      unawaited(_draw(key, priority == Priority.preview ? Priority.visible : priority));
    });
  }

  Future<void> _draw(TileKey key, Priority priority) async {
    final job = _jobs[key] = _document.render(key, priority);
    final image = await job.result;
    final current = identical(_jobs[key], job);
    if (current) _jobs.remove(key);
    if (_disposed || image == null) {
      image?.dispose();
      if (current && !_disposed) _failed.add(key);
      return;
    }
    if (_images.containsKey(key)) {
      image.dispose();
      return;
    }
    _images[key] = image;
    _bytes += _size(key);
    while (_bytes > maxBytes && _images.length > 1) {
      final oldest = _images.keys.first;
      _images.remove(oldest)!.dispose();
      _bytes -= _size(oldest);
    }
    notifyListeners();
  }

  static int _size(TileKey key) => key.width * key.height * 4;

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    _view.removeListener(update);
    for (final job in _jobs.values) {
      job.cancel();
    }
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }
}
