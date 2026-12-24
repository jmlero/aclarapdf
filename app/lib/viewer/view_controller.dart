import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Where the reader is looking. Pages are stacked in one column, and positions
/// in that column are in points, so they do not change with the zoom.
class PdfViewController extends ChangeNotifier {
  PdfViewController(this.pageSizes) {
    var top = pageGap;
    for (final size in pageSizes) {
      _tops.add(top);
      top += size.height + pageGap;
      _columnWidth = max(_columnWidth, size.width);
    }
    _columnHeight = top;
  }

  static const pageGap = 12.0;
  static const minZoom = 0.1;
  static const maxZoom = 64.0;

  final List<Size> pageSizes;
  final _tops = <double>[];
  double _columnWidth = 1;
  double _columnHeight = 0;

  Size _viewport = Size.zero;
  double _zoom = 1;
  Offset _origin = Offset.zero; // column position at the top left of the viewport
  bool _fitWidth = true;

  Size get viewport => _viewport;

  /// Logical pixels per point.
  double get zoom => _zoom;

  /// Takes the new size without notifying, because it is called during layout.
  /// Returns whether anything changed, so the caller can [notify] after the frame.
  bool resize(Size value) {
    if (value == _viewport || value.isEmpty) return false;
    final first = _viewport.isEmpty;
    _viewport = value;
    if (_fitWidth) {
      _zoom = _fitWidthZoom;
      if (first) _origin = Offset.zero;
    }
    _clamp();
    return true;
  }

  void notify() => notifyListeners();

  double get _fitWidthZoom =>
      (_viewport.width / (_columnWidth + 2 * pageGap)).clamp(minZoom, maxZoom);

  Rect pageRect(int page) {
    final size = pageSizes[page];
    return Rect.fromLTWH((_columnWidth - size.width) / 2, _tops[page], size.width, size.height);
  }

  /// The page in viewport pixels.
  Rect pageOnScreen(int page) {
    final rect = pageRect(page).shift(-_origin);
    return Rect.fromLTRB(
      rect.left * _zoom,
      rect.top * _zoom,
      rect.right * _zoom,
      rect.bottom * _zoom,
    );
  }

  int _pageAt(double y) {
    var low = 0, high = _tops.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_tops[middle] <= y) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// First and last page on screen, counting from 0.
  (int, int) get visiblePages {
    if (pageSizes.isEmpty) return (0, -1);
    return (_pageAt(_origin.dy), _pageAt(_origin.dy + _viewport.height / _zoom));
  }

  /// The page a third of the way down the screen.
  int get currentPage =>
      pageSizes.isEmpty ? 0 : _pageAt(_origin.dy + _viewport.height / _zoom / 3);

  /// How far the document can still move, as a fraction for the scroll bar.
  (double, double) get verticalExtent {
    final visible = _viewport.height / _zoom;
    return (_origin.dy / _columnHeight, visible / _columnHeight);
  }

  void scrollBy(Offset pixels) {
    _origin += pixels / _zoom;
    _changed();
  }

  void scrollToFraction(double fraction) {
    _origin = Offset(_origin.dx, fraction * _columnHeight);
    _changed();
  }

  /// Zooms while keeping the point under [focal] in place.
  void zoomBy(double factor, {Offset? focal}) {
    final at = focal ?? _viewport.center(Offset.zero);
    final anchor = _origin + at / _zoom;
    _zoom = (_zoom * factor).clamp(minZoom, maxZoom);
    _origin = anchor - at / _zoom;
    _fitWidth = false;
    _changed();
  }

  void fitWidth() {
    final top = _origin.dy;
    _fitWidth = true;
    _zoom = _fitWidthZoom;
    _origin = Offset(0, top);
    _changed();
  }

  void goToPage(int page) {
    if (pageSizes.isEmpty) return;
    _origin = Offset(_origin.dx, _tops[page.clamp(0, _tops.length - 1)] - pageGap);
    _changed();
  }

  /// Scrolls only if [rect], in points on [page], is not already on screen.
  void reveal(int page, Rect rect) {
    final target = rect.shift(pageRect(page).topLeft);
    final screen = _origin & (_viewport / _zoom);
    if (screen.contains(target.topLeft) && screen.contains(target.bottomRight)) return;
    _origin = target.center - Offset(screen.width / 2, screen.height / 3);
    _changed();
  }

  void _changed() {
    if (_viewport.isEmpty) return;
    _clamp();
    notifyListeners();
  }

  void _clamp() {
    final width = _viewport.width / _zoom, height = _viewport.height / _zoom;
    final room = _columnWidth + 2 * pageGap;
    _origin = Offset(
      room <= width
          ? (_columnWidth - width) / 2
          : _origin.dx.clamp(-pageGap, _columnWidth + pageGap - width),
      _columnHeight <= height
          ? (_columnHeight - height) / 2
          : _origin.dy.clamp(0, _columnHeight - height),
    );
  }
}
