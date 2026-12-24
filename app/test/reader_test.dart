import 'dart:io';
import 'dart:ui' as ui;

import 'package:aclarapdf/main.dart';
import 'package:aclarapdf/viewer/pdf_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_pdf.dart';

/// Set to a folder to keep screenshots.
final _screenshots = Platform.environment['ACLARAPDF_SCREENSHOTS'];

/// Lets the real engine work until [done], drawing frames in between.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 100));
    if (done()) return;
  }
  fail('timed out');
}

PdfViewState _view(WidgetTester tester) => tester.state(find.byType(PdfView));

Future<void> _open(WidgetTester tester, String path) async {
  tester.view.physicalSize = const Size(1600, 1200);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(child: AclaraApp(pickFile: () async => path)));
  await tester.tap(find.text('Open a PDF'));
  await _until(tester, () => find.byType(PdfView).evaluate().isNotEmpty);
  await _settled(tester);
}

Future<void> _settled(WidgetTester tester) => _until(tester, () => _view(tester).tiles.isIdle);

Future<ByteData> _screenshot(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    if (_screenshots != null) {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_screenshots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
    return image.toByteData();
  }))!;
}

/// The color at a position in logical pixels.
List<int> _color(ByteData pixels, Offset at) {
  final offset = ((at.dy * 2).round() * 1600 + (at.dx * 2).round()) * 4;
  return [for (var i = 0; i < 3; i++) pixels.getUint8(offset + i)];
}

Future<void> _command(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pump();
}

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('aclarapdf_test'));
  tearDown(() => directory.deleteSync(recursive: true));

  testWidgets('opens a file and shows sharp pages', (tester) async {
    await _open(tester, writeSamplePdf(directory).path);
    final view = _view(tester).widget.view;
    expect(find.text('sample.pdf'), findsOneWidget);
    expect(find.text(' / 10'), findsOneWidget);
    expect(_view(tester).tiles.scale, view.zoom * 2);

    final pixels = await _screenshot(tester, 'open');
    final page = view.pageOnScreen(0).shift(tester.getTopLeft(find.byType(PdfView)));
    expect(_color(pixels, page.topLeft + const Offset(20, 20)), [255, 0, 0]);
    expect(_color(pixels, page.topRight + const Offset(-20, 20)), [255, 255, 255]);
  });

  testWidgets('keys and the page number move through the pages', (tester) async {
    await _open(tester, writeSamplePdf(directory).path);
    final view = _view(tester).widget.view;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(view.currentPage, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(view.currentPage, greaterThanOrEqualTo(8));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(view.currentPage, 0);
    await tester.enterText(find.byType(TextField), '5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(view.currentPage, 4);
    await _settled(tester);
  });

  testWidgets('zoom keeps the focal point and draws sharp tiles again', (tester) async {
    await _open(tester, writeSamplePdf(directory).path);
    final view = _view(tester).widget.view;
    const focal = Offset(400, 200);
    final before = (focal - view.pageOnScreen(0).topLeft) / view.zoom;
    view.zoomBy(2, focal: focal);
    final after = (focal - view.pageOnScreen(0).topLeft) / view.zoom;
    expect((after - before).distance, lessThan(0.001));
    await tester.pump();
    await _screenshot(tester, 'zooming');
    await _settled(tester);
    expect(_view(tester).tiles.scale, view.zoom * 2);
    await _screenshot(tester, 'zoomed');
  });

  testWidgets('searches the whole document', (tester) async {
    await _open(tester, writeSamplePdf(directory).path);
    final search = _view(tester).widget.search;
    await _command(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(find.byType(TextField), 'needle');
    await _until(tester, () => search.words == 'needle' && !search.searching);
    expect(find.text('1 of 4'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous match'));
    await tester.pump();
    expect(find.text('4 of 4'), findsOneWidget);
    expect(_view(tester).widget.view.visiblePages.$2, 9);
    await _settled(tester);
    await _screenshot(tester, 'search');
    await tester.tap(find.byTooltip('Close search'));
    await tester.pump();
    expect(search.count, 0);
  });

  testWidgets('says so when a file is not a PDF', (tester) async {
    final file = File('${directory.path}/broken.pdf')..writeAsStringSync('not a pdf');
    await tester.pumpWidget(AclaraApp(initialPath: file.path));
    await _until(tester, () => find.textContaining('Could not open').evaluate().isNotEmpty);
    expect(find.text('Open a PDF'), findsOneWidget);
  });
}
