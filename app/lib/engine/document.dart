import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';

import 'bindings.dart' as native;

class PdfException implements Exception {
  const PdfException(this.message, {this.needsPassword = false});

  final String message;
  final bool needsPassword;

  @override
  String toString() => message;
}

/// Part of a page, in pixels, with the page drawn at [scale] pixels per point.
typedef TileKey = ({int page, double scale, int x, int y, int width, int height});

/// One search result. [rects] are in points from the top left of the page.
typedef PdfMatch = ({int page, List<ui.Rect> rects});

/// Lower runs first.
enum Priority { visible, preview, prefetch, search }

/// Work that can be cancelled. The result is null if it was cancelled or failed.
class PdfJob<T> {
  PdfJob._(this._priority, this._message, this._convert, this._owner);

  final Priority _priority;
  final Object _message;
  final FutureOr<T?> Function(Object? reply) _convert;
  final PdfDocument _owner;
  final _completer = Completer<T?>();
  Pointer<native.NativeCancel> _cancel = nullptr;
  bool _cancelled = false;

  Future<T?> get result => _completer.future;

  void cancel() => _owner._cancelJob(this);
}

/// An open PDF. PDFium runs one call at a time, so each document has a single
/// worker isolate, and the queue on this side decides what it does next.
class PdfDocument {
  PdfDocument._(this._worker, this._replies, this.pageSizes);

  static const _statusPassword = 3; // aclarapdf::Status::password_required

  final SendPort _worker;
  final StreamIterator<Object?> _replies;

  /// Displayed page sizes in points.
  final List<ui.Size> pageSizes;

  final _queues = {for (final p in Priority.values) p: ListQueue<PdfJob<Object?>>()};
  PdfJob<Object?>? _running;
  bool _closed = false;
  Completer<void>? _idle;

  static Future<PdfDocument> open(String path, {String? password}) async {
    final port = ReceivePort();
    await Isolate.spawn(_workerMain, (port.sendPort, path, password), debugName: 'pdf');
    final replies = StreamIterator<Object?>(port);
    await replies.moveNext();
    switch (replies.current) {
      case (final SendPort worker, final List<double> sizes):
        return PdfDocument._(worker, replies, [
          for (var i = 0; i < sizes.length; i += 2) ui.Size(sizes[i], sizes[i + 1]),
        ]);
      case (final int status, final String message):
        await replies.cancel();
        throw PdfException(message, needsPassword: status == _statusPassword);
      default:
        await replies.cancel();
        throw const PdfException('engine error');
    }
  }

  PdfJob<ui.Image> render(TileKey tile, Priority priority) =>
      _add(PdfJob._(priority, tile, (reply) => _toImage(tile, reply as int?), this));

  PdfJob<List<PdfMatch>> find(int page, String words) => _add(
    PdfJob._(Priority.search, (page, words), (reply) {
      return [
        for (final rects in (reply as List<List<double>>? ?? const []))
          (
            page: page,
            rects: [
              for (var i = 0; i < rects.length; i += 4)
                ui.Rect.fromLTRB(rects[i], rects[i + 1], rects[i + 2], rects[i + 3]),
            ],
          ),
      ];
    }, this),
  );

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final queue in _queues.values) {
      while (queue.isNotEmpty) {
        queue.removeFirst()._completer.complete(null);
      }
    }
    final running = _running;
    if (running != null) {
      _cancelJob(running);
      await (_idle = Completer<void>()).future;
    }
    _worker.send(null);
    await _replies.cancel();
  }

  PdfJob<T> _add<T>(PdfJob<T> job) {
    if (_closed) {
      job._completer.complete(null);
    } else {
      _queues[job._priority]!.add(job);
      if (_running == null) unawaited(_run());
    }
    return job;
  }

  void _cancelJob(PdfJob<Object?> job) {
    if (job._cancelled || job._completer.isCompleted) return;
    job._cancelled = true;
    if (_queues[job._priority]!.remove(job)) {
      job._completer.complete(null);
    } else if (job._cancel != nullptr) {
      native.cancelTrigger(job._cancel);
    }
  }

  Future<void> _run() async {
    while (true) {
      final queue = _queues.values.where((q) => q.isNotEmpty).firstOrNull;
      if (queue == null) break;
      final job = _running = queue.removeFirst();
      job._cancel = native.cancelCreate();
      _worker.send((job._message, job._cancel.address));
      await _replies.moveNext();
      final reply = _replies.current;
      native.cancelDestroy(job._cancel);
      job._cancel = nullptr;
      // Not awaited, so the worker gets its next job right away.
      unawaited(_finish(job, reply));
    }
    _running = null;
    _idle?.complete();
  }

  static Future<void> _finish(PdfJob<Object?> job, Object? reply) async {
    // Convert even after a cancel: it also frees the pixels.
    final result = await job._convert(reply);
    if (job._cancelled) {
      if (result is ui.Image) result.dispose();
      job._completer.complete(null);
    } else {
      job._completer.complete(result);
    }
  }

  static Future<ui.Image?> _toImage(TileKey tile, int? address) async {
    if (address == null) return null;
    final pixels = Pointer<Uint8>.fromAddress(address);
    final ui.ImmutableBuffer buffer;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(
        pixels.asTypedList(tile.width * tile.height * 4),
      );
    } finally {
      malloc.free(pixels);
    }
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: tile.width,
      height: tile.height,
      pixelFormat: ui.PixelFormat.bgra8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }
}

// ---------------------------------------------------------------------------
// Worker isolate
// ---------------------------------------------------------------------------

Future<void> _workerMain((SendPort, String, String?) start) async {
  final (replies, path, password) = start;
  final status = malloc<Int32>();
  final nativePath = path.toNativeUtf8();
  final nativePassword = password == null ? nullptr : password.toNativeUtf8();
  final document = native.documentOpen(nativePath, nativePassword, status);
  malloc.free(nativePath);
  if (nativePassword != nullptr) malloc.free(nativePassword);
  if (document == nullptr) {
    replies.send((status.value, native.statusText(status.value).toDartString()));
    malloc.free(status);
    return;
  }

  final width = malloc<Double>(), height = malloc<Double>();
  final sizes = <double>[];
  for (var i = 0; i < native.documentPageCount(document); i++) {
    native.documentPageSize(document, i, width, height);
    sizes.addAll([width.value, height.value]);
  }
  malloc.free(width);
  malloc.free(height);

  final pages = _PageCache(document, status);
  final jobs = ReceivePort();
  replies.send((jobs.sendPort, sizes));
  await for (final job in jobs) {
    switch (job) {
      case (final TileKey tile, final int cancel):
        replies.send(_render(pages, tile, Pointer.fromAddress(cancel)));
      case ((final int page, final String words), int _):
        replies.send(_find(pages, page, words));
      default:
        jobs.close();
    }
  }
  pages.close();
  native.documentClose(document);
  malloc.free(status);
}

int? _render(_PageCache pages, TileKey tile, Pointer<native.NativeCancel> cancel) {
  final page = pages[tile.page];
  if (page == nullptr) return null;
  final stride = tile.width * 4;
  final pixels = malloc<Uint8>(stride * tile.height);
  final result = native.pageRender(
    page,
    tile.scale,
    tile.x,
    tile.y,
    tile.width,
    tile.height,
    pixels,
    stride,
    cancel,
  );
  if (result == 0) return pixels.address;
  malloc.free(pixels);
  return null;
}

List<List<double>> _find(_PageCache pages, int index, String words) {
  final page = pages[index];
  if (page == nullptr) return const [];
  final nativeWords = words.toNativeUtf8();
  final count = malloc<Int32>();
  final rects = native.pageFind(page, nativeWords, 0, count);
  final matches = <List<double>>[];
  for (var i = 0; i < count.value; i++) {
    final rect = (rects + i).ref;
    if (rect.match >= matches.length) matches.add([]);
    matches.last.addAll([rect.left, rect.top, rect.right, rect.bottom]);
  }
  if (rects != nullptr) native.nativeFree(rects.cast());
  malloc.free(count);
  malloc.free(nativeWords);
  return matches;
}

/// Keeps the last few pages parsed, so drawing more tiles of them is fast.
class _PageCache {
  _PageCache(this._document, this._status);

  static const _limit = 8;

  final Pointer<native.NativeDocument> _document;
  final Pointer<Int32> _status;
  final _pages = <int, Pointer<native.NativePage>>{}; // oldest first

  Pointer<native.NativePage> operator [](int index) {
    final page = _pages.remove(index) ?? native.pageLoad(_document, index, _status);
    if (page == nullptr) return page;
    _pages[index] = page;
    if (_pages.length > _limit) native.pageClose(_pages.remove(_pages.keys.first)!);
    return page;
  }

  void close() {
    _pages.values.forEach(native.pageClose);
    _pages.clear();
  }
}
