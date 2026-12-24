import 'dart:math';
import 'dart:ui' show Image;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide Image;

import '../engine/document.dart';
import 'search_controller.dart';
import 'tile_store.dart';
import 'view_controller.dart';

/// The scrolling, zooming column of pages.
class PdfView extends StatefulWidget {
  const PdfView({super.key, required this.document, required this.view, required this.search});

  final PdfDocument document;
  final PdfViewController view;
  final PdfSearchController search;

  @override
  State<PdfView> createState() => PdfViewState();
}

class PdfViewState extends State<PdfView> with SingleTickerProviderStateMixin {
  late final tiles = TileStore(widget.document, widget.view);
  late final Ticker _ticker = createTicker(_glide);
  FrictionSimulation? _glideX, _glideY;
  Offset _glided = Offset.zero;
  double _lastScale = 1;

  PdfViewController get _view => widget.view;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    tiles.pixelRatio = MediaQuery.devicePixelRatioOf(context);
  }

  @override
  void dispose() {
    _ticker.dispose();
    tiles.dispose();
    super.dispose();
  }

  void _onStart(ScaleStartDetails details) {
    _ticker.stop();
    _lastScale = 1;
  }

  void _onUpdate(ScaleUpdateDetails details) {
    _view.scrollBy(-details.focalPointDelta);
    if (details.scale != _lastScale) {
      _view.zoomBy(details.scale / _lastScale, focal: details.localFocalPoint);
      _lastScale = details.scale;
    }
  }

  void _onEnd(ScaleEndDetails details) {
    final speed = details.velocity.pixelsPerSecond;
    if (speed.distance < 50 || _lastScale != 1) return;
    _glideX = FrictionSimulation(0.135, 0, -speed.dx);
    _glideY = FrictionSimulation(0.135, 0, -speed.dy);
    _glided = Offset.zero;
    _ticker.start();
  }

  void _glide(Duration elapsed) {
    final time = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final position = Offset(_glideX!.x(time), _glideY!.x(time));
    _view.scrollBy(position - _glided);
    _glided = position;
    if (_glideX!.dx(time).abs() < 5 && _glideY!.dx(time).abs() < 5) _ticker.stop();
  }

  void _onSignal(PointerSignalEvent event) {
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      _ticker.stop();
      final keyboard = HardwareKeyboard.instance;
      if (event is PointerScaleEvent) {
        _view.zoomBy(event.scale, focal: event.localPosition);
      } else if (event is PointerScrollEvent) {
        if (keyboard.isControlPressed || keyboard.isMetaPressed) {
          _view.zoomBy(exp(-event.scrollDelta.dy / 300), focal: event.localPosition);
        } else {
          _view.scrollBy(event.scrollDelta);
        }
      }
    });
  }

  void _dragScrollBar(double y) {
    final (_, size) = _view.verticalExtent;
    _ticker.stop();
    _view.scrollToFraction(y / _view.viewport.height - size / 2);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_view.resize(constraints.biggest)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _view.notify();
          });
        }
        return Listener(
          onPointerSignal: _onSignal,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                supportedDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.trackpad,
                },
                onScaleStart: _onStart,
                onScaleUpdate: _onUpdate,
                onScaleEnd: _onEnd,
                child: RepaintBoundary(
                  child: CustomPaint(painter: _PagesPainter(_view, tiles, widget.search)),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: (details) => _dragScrollBar(details.localPosition.dy),
                  onVerticalDragUpdate: (details) => _dragScrollBar(details.localPosition.dy),
                  child: CustomPaint(
                    size: const Size(14, double.infinity),
                    painter: _ScrollBarPainter(_view),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PagesPainter extends CustomPainter {
  _PagesPainter(this.view, this.tiles, this.search)
    : super(repaint: Listenable.merge([view, tiles, search]));

  final PdfViewController view;
  final TileStore tiles;
  final PdfSearchController search;

  static final _paper = Paint()..color = const Color(0xFFFFFFFF);
  static final _stretched = Paint()..filterQuality = FilterQuality.medium;
  static final _exact = Paint()..filterQuality = FilterQuality.none;
  static final _match = Paint()
    ..color = const Color(0xFFFFE98A)
    ..blendMode = BlendMode.multiply;
  static final _selectedMatch = Paint()
    ..color = const Color(0xFFFFA63D)
    ..blendMode = BlendMode.multiply;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final (first, last) = view.visiblePages;
    for (var page = first; page <= last; page++) {
      _paintPage(canvas, page);
    }
  }

  void _paintPage(Canvas canvas, int page) {
    final ratio = tiles.pixelRatio;
    var rect = view.pageOnScreen(page);
    final sharp = (tiles.scale - view.zoom * ratio).abs() < 1e-9;
    if (sharp) {
      // Line tiles up with screen pixels, so that text is not resampled.
      final (width, height) = TileStore.pagePixels(view.pageSizes[page], tiles.scale);
      rect = Rect.fromLTWH(
        (rect.left * ratio).roundToDouble() / ratio,
        (rect.top * ratio).roundToDouble() / ratio,
        width / ratio,
        height / ratio,
      );
    }
    canvas.drawRect(rect, _paper);

    final preview = tiles.previewKey(page);
    final current = tiles.tiles(page).toList();
    final ready = [
      for (final key in current)
        if (tiles.image(key) case final image?) (key, image),
    ];
    if (ready.length < current.length || !sharp) {
      if (tiles.image(preview) case final image?) _paintTile(canvas, rect, preview, image, false);
      for (final (key, image) in tiles.otherTiles(page).toList()) {
        _paintTile(canvas, rect, key, image, false);
      }
    }
    for (final (key, image) in ready) {
      _paintTile(canvas, rect, key, image, sharp);
    }

    final selected = search.selected;
    final zoomX = rect.width / view.pageSizes[page].width;
    final zoomY = rect.height / view.pageSizes[page].height;
    for (final match in search.onPage(page)) {
      for (final r in match.rects) {
        canvas.drawRect(
          Rect.fromLTRB(
            rect.left + r.left * zoomX,
            rect.top + r.top * zoomY,
            rect.left + r.right * zoomX,
            rect.top + r.bottom * zoomY,
          ).inflate(1),
          identical(match, selected) ? _selectedMatch : _match,
        );
      }
    }
  }

  void _paintTile(Canvas canvas, Rect page, TileKey key, Image image, bool exact) {
    final (width, height) = TileStore.pagePixels(view.pageSizes[key.page], key.scale);
    final toX = page.width / width, toY = page.height / height;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, key.width.toDouble(), key.height.toDouble()),
      Rect.fromLTWH(
        page.left + key.x * toX,
        page.top + key.y * toY,
        key.width * toX,
        key.height * toY,
      ),
      exact ? _exact : _stretched,
    );
  }

  @override
  bool shouldRepaint(_PagesPainter old) =>
      old.view != view || old.tiles != tiles || old.search != search;
}

class _ScrollBarPainter extends CustomPainter {
  _ScrollBarPainter(this.view) : super(repaint: view);

  final PdfViewController view;

  @override
  void paint(Canvas canvas, Size size) {
    final (start, length) = view.verticalExtent;
    if (length >= 1) return;
    final height = max(28.0, length * size.height);
    final top = start / (1 - length) * (size.height - height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(4, top + 2, size.width - 7, height - 4),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0x66808080),
    );
  }

  @override
  bool shouldRepaint(_ScrollBarPainter old) => old.view != view;
}
