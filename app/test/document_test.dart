import 'dart:io';
import 'dart:ui' as ui;

import 'package:aclarapdf/engine/document.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_pdf.dart';

void main() {
  late Directory directory;
  late File sample;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('aclarapdf_test');
    sample = writeSamplePdf(directory);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  const tile = (page: 0, scale: 1.0, x: 0, y: 0, width: 100, height: 50);

  test('opens, draws and searches', () async {
    final document = await PdfDocument.open(sample.path);
    expect(document.pageSizes, List.filled(10, const ui.Size(200, 300)));

    final image = (await document.render(tile, Priority.visible).result)!;
    expect((image.width, image.height), (100, 50));
    final bytes = (await image.toByteData())!.buffer.asUint8List();
    expect(bytes.sublist(0, 4), [255, 0, 0, 255], reason: 'red square');
    expect(bytes.sublist(50 * 4, 50 * 4 + 4), [255, 255, 255, 255], reason: 'white paper');
    image.dispose();

    final matches = (await document.find(3, 'NEEDLE').result)!;
    expect(matches.single.page, 3);
    final rect = matches.single.rects.single;
    expect(rect.left, closeTo(41, 2));
    expect(rect.center.dy, closeTo(134, 6));
    expect(await document.find(1, 'needle').result, isEmpty);
    await document.close();
  });

  test('reports files it cannot open', () async {
    await expectLater(PdfDocument.open('${directory.path}/none.pdf'), throwsA(isA<PdfException>()));
  });

  test('cancelling and closing always complete the jobs', () async {
    final document = await PdfDocument.open(sample.path);
    final jobs = [for (var i = 0; i < 20; i++) document.render(tile, Priority.prefetch)];
    for (final job in jobs.skip(5).take(10)) {
      job.cancel();
    }
    final closing = document.close();
    final results = await Future.wait(jobs.map((job) => job.result));
    await closing;
    expect(results.skip(5).take(10), everyElement(isNull));
    expect(await document.render(tile, Priority.visible).result, isNull);
  });

  test('visible work runs before search', () async {
    final document = await PdfDocument.open(sample.path);
    final order = <String>[];
    final searches = [
      for (var i = 0; i < 5; i++)
        document.find(i, 'Page').result.then((_) => order.add('search')),
    ];
    final render = document.render(tile, Priority.visible).result.then((_) => order.add('visible'));
    await Future.wait([...searches, render]);
    expect(order.indexOf('visible'), lessThan(3));
    await document.close();
  });
}
