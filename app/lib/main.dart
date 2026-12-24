import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_page.dart';

void main(List<String> args) => runApp(AclaraApp(initialPath: args.firstOrNull));

class AclaraApp extends StatelessWidget {
  const AclaraApp({super.key, this.initialPath, this.pickFile = _pickPdf});

  final String? initialPath;
  final Future<String?> Function() pickFile;

  static Future<String?> _pickPdf() async {
    const pdf = XTypeGroup(
      label: 'PDF',
      extensions: ['pdf'],
      mimeTypes: ['application/pdf'],
      uniformTypeIdentifiers: ['com.adobe.pdf'],
    );
    return (await openFile(acceptedTypeGroups: [pdf]))?.path;
  }

  static ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2F6F73), brightness: brightness),
    visualDensity: VisualDensity.compact,
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AclaraPDF',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: ReaderPage(initialPath: initialPath, pickFile: pickFile),
  );
}
