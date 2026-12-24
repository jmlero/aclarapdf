import 'dart:convert';
import 'dart:io';

/// Writes a PDF with [pages] pages of 200 x 300 points. Each has a red square in
/// the top left corner, "Page N", and the word "needle" on every third page.
File writeSamplePdf(Directory directory, {int pages = 10}) {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count $pages /Kids [${[for (var i = 0; i < pages; i++) '${4 + i * 2} 0 R'].join(' ')}] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (var i = 0; i < pages; i++) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents ${5 + i * 2} 0 R'
          ' /Resources << /Font << /F1 3 0 R >> >> >>',
      _stream(
        '1 0 0 rg 0 280 20 20 re f 0 g BT /F1 18 Tf 40 200 Td (Page ${i + 1}) Tj'
        '${i % 3 == 0 ? ' 0 -40 Td (needle here) Tj' : ''} ET',
      ),
    ],
  ];
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Root 1 0 R /Size ${objects.length + 1} >>\nstartxref\n$xref\n%%EOF\n');
  return File('${directory.path}/sample.pdf')..writeAsBytesSync(ascii.encode(out.toString()));
}

String _stream(String body) => '<< /Length ${body.length} >>\nstream\n$body\nendstream';
