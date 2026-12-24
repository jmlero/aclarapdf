import 'package:flutter/foundation.dart';

import '../engine/document.dart';
import 'view_controller.dart';

/// Searches the document page by page, starting from the page on screen.
class PdfSearchController extends ChangeNotifier {
  PdfSearchController(this._document, this._view);

  final PdfDocument _document;
  final PdfViewController _view;
  final _byPage = <int, List<PdfMatch>>{};
  PdfJob<List<PdfMatch>>? _job;
  int _run = 0;
  String _words = '';
  (int, int)? _selected; // page, position in that page
  int count = 0;
  bool searching = false;

  String get words => _words;
  List<PdfMatch> onPage(int page) => _byPage[page] ?? const [];
  PdfMatch? get selected => switch (_selected) {
    (final page, final index) => _byPage[page]![index],
    null => null,
  };

  /// The position of the selected match in the document, from 1.
  int get selectedNumber {
    final selected = _selected;
    if (selected == null) return 0;
    var before = 0;
    _byPage.forEach((page, matches) {
      if (page < selected.$1) before += matches.length;
    });
    return before + selected.$2 + 1;
  }

  Future<void> search(String words) async {
    if (words == _words) return;
    final run = ++_run;
    _job?.cancel();
    _words = words;
    _byPage.clear();
    _selected = null;
    count = 0;
    searching = words.isNotEmpty;
    notifyListeners();
    if (words.isEmpty) return;

    final pages = _view.pageSizes.length;
    final start = _view.currentPage;
    for (var i = 0; i < pages; i++) {
      final page = (start + i) % pages;
      _job = _document.find(page, words);
      final matches = await _job!.result;
      if (run != _run) return;
      if (matches == null || matches.isEmpty) continue;
      _byPage[page] = matches;
      count += matches.length;
      if (_selected == null) {
        _select(page, 0);
      } else {
        notifyListeners();
      }
    }
    searching = false;
    notifyListeners();
  }

  void next() => _move(1);
  void previous() => _move(-1);

  void _move(int step) {
    final selected = _selected;
    if (selected == null) return;
    final (page, index) = selected;
    final target = index + step;
    if (target >= 0 && target < _byPage[page]!.length) return _select(page, target);
    final pages = _byPage.keys.toList()..sort();
    final next = pages[(pages.indexOf(page) + step) % pages.length];
    _select(next, step > 0 ? 0 : _byPage[next]!.length - 1);
  }

  void _select(int page, int index) {
    _selected = (page, index);
    final rects = _byPage[page]![index].rects;
    if (rects.isNotEmpty) _view.reveal(page, rects.first);
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    _job?.cancel();
    super.dispose();
  }
}
