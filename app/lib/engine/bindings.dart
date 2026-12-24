/// Hand-written bindings for `engine/include/aclarapdf/c_api.h`.
@DefaultAsset('package:aclarapdf/engine/bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class NativeDocument extends Opaque {}

final class NativePage extends Opaque {}

final class NativeCancel extends Opaque {}

final class NativeMatchRect extends Struct {
  @Int32()
  external int match;
  @Double()
  external double left;
  @Double()
  external double top;
  @Double()
  external double right;
  @Double()
  external double bottom;
}

@Native<Pointer<Utf8> Function(Int32)>(symbol: 'aclara_status_text')
external Pointer<Utf8> statusText(int status);

@Native<Pointer<NativeDocument> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Int32>)>(
  symbol: 'aclara_document_open',
)
external Pointer<NativeDocument> documentOpen(
  Pointer<Utf8> path,
  Pointer<Utf8> password,
  Pointer<Int32> status,
);

@Native<Void Function(Pointer<NativeDocument>)>(symbol: 'aclara_document_close')
external void documentClose(Pointer<NativeDocument> document);

@Native<Int32 Function(Pointer<NativeDocument>)>(symbol: 'aclara_document_page_count')
external int documentPageCount(Pointer<NativeDocument> document);

@Native<Void Function(Pointer<NativeDocument>, Int32, Pointer<Double>, Pointer<Double>)>(
  symbol: 'aclara_document_page_size',
)
external void documentPageSize(
  Pointer<NativeDocument> document,
  int index,
  Pointer<Double> width,
  Pointer<Double> height,
);

@Native<Pointer<NativePage> Function(Pointer<NativeDocument>, Int32, Pointer<Int32>)>(
  symbol: 'aclara_page_load',
)
external Pointer<NativePage> pageLoad(
  Pointer<NativeDocument> document,
  int index,
  Pointer<Int32> status,
);

@Native<Void Function(Pointer<NativePage>)>(symbol: 'aclara_page_close')
external void pageClose(Pointer<NativePage> page);

@Native<
  Int32 Function(
    Pointer<NativePage>,
    Double,
    Int32,
    Int32,
    Int32,
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<NativeCancel>,
  )
>(symbol: 'aclara_page_render')
external int pageRender(
  Pointer<NativePage> page,
  double scale,
  int x,
  int y,
  int width,
  int height,
  Pointer<Uint8> pixels,
  int stride,
  Pointer<NativeCancel> cancel,
);

@Native<
  Pointer<NativeMatchRect> Function(Pointer<NativePage>, Pointer<Utf8>, Int32, Pointer<Int32>)
>(symbol: 'aclara_page_find')
external Pointer<NativeMatchRect> pageFind(
  Pointer<NativePage> page,
  Pointer<Utf8> words,
  int matchCase,
  Pointer<Int32> rectCount,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'aclara_free')
external void nativeFree(Pointer<Void> memory);

@Native<Pointer<NativeCancel> Function()>(symbol: 'aclara_cancel_create')
external Pointer<NativeCancel> cancelCreate();

@Native<Void Function(Pointer<NativeCancel>)>(symbol: 'aclara_cancel_trigger')
external void cancelTrigger(Pointer<NativeCancel> cancel);

@Native<Void Function(Pointer<NativeCancel>)>(symbol: 'aclara_cancel_destroy')
external void cancelDestroy(Pointer<NativeCancel> cancel);
