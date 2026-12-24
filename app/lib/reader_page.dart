import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'engine/document.dart';
import 'viewer/pdf_view.dart';
import 'viewer/search_controller.dart';
import 'viewer/view_controller.dart';

/// Everything that belongs to one open file.
class _OpenFile {
  _OpenFile(this.name, this.document);

  final String name;
  final PdfDocument document;
  late final view = PdfViewController(document.pageSizes);
  late final search = PdfSearchController(document, view);

  void dispose() {
    search.dispose();
    view.dispose();
    unawaited(document.close());
  }
}

class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, this.initialPath, required this.pickFile});

  final String? initialPath;
  final Future<String?> Function() pickFile;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final _focus = FocusNode();
  final _searchFocus = FocusNode();
  final _searchText = TextEditingController();
  Timer? _searchDelay;
  _OpenFile? _file;
  bool _loading = false;
  bool _showSearch = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialPath case final path?) unawaited(_open(path));
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _file?.dispose();
    _focus.dispose();
    _searchFocus.dispose();
    _searchText.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final path = await widget.pickFile();
    if (path != null) await _open(path);
  }

  Future<void> _open(String path) async {
    if (_loading) return;
    setState(() => _loading = true);
    PdfDocument? document;
    String? password;
    try {
      while (document == null) {
        try {
          document = await PdfDocument.open(path, password: password);
        } on PdfException catch (error) {
          if (!mounted) return;
          if (!error.needsPassword) {
            _showError(error.message);
            return;
          }
          password = await _askPassword(again: password != null);
          if (password == null) return;
        }
      }
      if (!mounted) {
        unawaited(document.close());
        return;
      }
      final old = _file;
      _searchDelay?.cancel();
      _searchText.clear();
      setState(() {
        _file = _OpenFile(path.split(RegExp(r'[/\\]')).last, document!);
        _showSearch = false;
      });
      // The old view still listens until the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      _focus.requestFocus();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text('Could not open the file: $message')));

  Future<String?> _askPassword({required bool again}) {
    final text = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('This file is protected'),
        content: TextField(
          controller: text,
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(
            labelText: 'Password',
            errorText: again ? 'That password did not work' : null,
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, text.text),
            child: const Text('Open'),
          ),
        ],
      ),
    );
  }

  void _openSearch() {
    if (_file == null) return;
    setState(() => _showSearch = true);
    _searchFocus.requestFocus();
    _searchText.selection = TextSelection(baseOffset: 0, extentOffset: _searchText.text.length);
  }

  void _closeSearch() {
    _searchDelay?.cancel();
    _searchText.clear();
    unawaited(_file?.search.search(''));
    setState(() => _showSearch = false);
    _focus.requestFocus();
  }

  void _searchChanged(String words) {
    _searchDelay?.cancel();
    _searchDelay = Timer(
      const Duration(milliseconds: 150),
      () => unawaited(_file?.search.search(words)),
    );
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator command(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, meta: mac, control: !mac, shift: shift);
    final file = _file;
    return {
      command(LogicalKeyboardKey.keyO): _pick,
      if (file != null) ...{
        command(LogicalKeyboardKey.keyF): _openSearch,
        command(LogicalKeyboardKey.keyG): file.search.next,
        command(LogicalKeyboardKey.keyG, shift: true): file.search.previous,
        command(LogicalKeyboardKey.equal): () => file.view.zoomBy(1.25),
        command(LogicalKeyboardKey.equal, shift: true): () => file.view.zoomBy(1.25),
        command(LogicalKeyboardKey.minus): () => file.view.zoomBy(0.8),
        command(LogicalKeyboardKey.digit0): file.view.fitWidth,
        if (_showSearch) const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
    };
  }

  /// Keys that move the page. They apply only while the page has the focus, so
  /// they do not get in the way of typing.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final view = _file?.view;
    if (view == null || event is KeyUpEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    final screen = view.viewport.height * 0.9;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        view.scrollBy(const Offset(0, 60));
      case LogicalKeyboardKey.arrowUp:
        view.scrollBy(const Offset(0, -60));
      case LogicalKeyboardKey.arrowRight:
        view.goToPage(view.currentPage + 1);
      case LogicalKeyboardKey.arrowLeft:
        view.goToPage(view.currentPage - 1);
      case LogicalKeyboardKey.pageDown:
        view.scrollBy(Offset(0, screen));
      case LogicalKeyboardKey.pageUp:
        view.scrollBy(Offset(0, -screen));
      case LogicalKeyboardKey.space:
        view.scrollBy(Offset(0, shift ? -screen : screen));
      case LogicalKeyboardKey.home:
        view.goToPage(0);
      case LogicalKeyboardKey.end:
        view.scrollToFraction(1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final colors = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          backgroundColor: colors.surfaceContainerHighest,
          body: Column(
            children: [
              if (file != null) _toolbar(file, colors),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: file == null
                    ? _Welcome(onOpen: _loading ? null : _pick)
                    : PdfView(
                        key: ObjectKey(file),
                        document: file.document,
                        view: file.view,
                        search: file.search,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(_OpenFile file, ColorScheme colors) {
    return Material(
      color: colors.surface,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Open',
                icon: const Icon(Icons.folder_open),
                onPressed: _loading ? null : _pick,
              ),
              const SizedBox(width: 4),
              Expanded(child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (_showSearch)
                _searchBar(file)
              else ...[
                _PageNumber(view: file.view, onDone: _focus.requestFocus),
                IconButton(
                  tooltip: 'Zoom out',
                  icon: const Icon(Icons.remove),
                  onPressed: () => file.view.zoomBy(0.8),
                ),
                ListenableBuilder(
                  listenable: file.view,
                  builder: (context, _) => SizedBox(
                    width: 52,
                    child: Text(
                      '${(file.view.zoom * 100).round()}%',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Zoom in',
                  icon: const Icon(Icons.add),
                  onPressed: () => file.view.zoomBy(1.25),
                ),
                IconButton(
                  tooltip: 'Fit width',
                  icon: const Icon(Icons.fit_screen),
                  onPressed: file.view.fitWidth,
                ),
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.search),
                  onPressed: _openSearch,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchBar(_OpenFile file) {
    return Row(
      children: [
        SizedBox(
          width: 220,
          child: TextField(
            controller: _searchText,
            focusNode: _searchFocus,
            decoration: const InputDecoration(
              hintText: 'Search',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: _searchChanged,
            onSubmitted: (_) {
              file.search.next();
              _searchFocus.requestFocus();
            },
          ),
        ),
        ListenableBuilder(
          listenable: file.search,
          builder: (context, _) {
            final search = file.search;
            final text = search.words.isEmpty
                ? ''
                : search.count > 0
                ? '${search.selectedNumber} of ${search.count}${search.searching ? '…' : ''}'
                : search.searching
                ? 'Searching…'
                : 'Not found';
            return SizedBox(width: 96, child: Text(text, textAlign: TextAlign.center));
          },
        ),
        IconButton(
          tooltip: 'Previous match',
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: file.search.previous,
        ),
        IconButton(
          tooltip: 'Next match',
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: file.search.next,
        ),
        IconButton(
          tooltip: 'Close search',
          icon: const Icon(Icons.close),
          onPressed: _closeSearch,
        ),
      ],
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onOpen});

  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('AclaraPDF', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.folder_open),
          label: const Text('Open a PDF'),
        ),
      ],
    ),
  );
}

/// "3 / 120". Type a number and press Enter to go to that page.
class _PageNumber extends StatefulWidget {
  const _PageNumber({required this.view, required this.onDone});

  final PdfViewController view;
  final VoidCallback onDone;

  @override
  State<_PageNumber> createState() => _PageNumberState();
}

class _PageNumberState extends State<_PageNumber> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.view.addListener(_update);
    _focus.addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(_PageNumber old) {
    super.didUpdateWidget(old);
    if (old.view == widget.view) return;
    old.view.removeListener(_update);
    widget.view.addListener(_update);
    _update();
  }

  @override
  void dispose() {
    widget.view.removeListener(_update);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _update() {
    final number = widget.view.pageSizes.isEmpty ? '0' : '${widget.view.currentPage + 1}';
    if (!_focus.hasFocus && _text.text != number) _text.text = number;
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 56,
        child: TextField(
          controller: _text,
          focusNode: _focus,
          textAlign: TextAlign.end,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(isDense: true, border: InputBorder.none),
          onSubmitted: (value) {
            final page = int.tryParse(value);
            if (page != null) widget.view.goToPage(page - 1);
            widget.onDone();
          },
        ),
      ),
      Text(' / ${widget.view.pageSizes.length}'),
      const SizedBox(width: 8),
    ],
  );
}
