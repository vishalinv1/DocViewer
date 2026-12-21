
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DocViewerApp());
}

class DocViewerApp extends StatelessWidget {
  const DocViewerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF3157D5);

    return MaterialApp(
      title: 'DocViewer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF7F8FC),
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0xFFE9ECF3)),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _opening = false;


  Future<void> _pickPdf() async {
    if (_opening) return;

    setState(() => _opening = true);

    try {
      final pickedFile = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );

      if (!mounted || pickedFile == null) return;

      final path = pickedFile.path;

      if (path == null || path.isEmpty) {
        _showMessage('Could not access this PDF file.');
        return;
      }

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfReaderPage(
            filePath: path,
            fileName: pickedFile.name,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        _showMessage('Unable to open PDF. Please try another file.');
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
      }
    }
  }


  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFD94343)),
            SizedBox(width: 10),
            Text(
              'DocViewer',
              style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.4),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
          children: [
            const Text(
              'Your documents\nbeautifully simple.',
              style: TextStyle(
                fontSize: 31,
                height: 1.16,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.0,
                color: Color(0xFF17213B),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Open and read PDF files stored on your device.',
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: Color(0xFF68728A),
              ),
            ),
            const SizedBox(height: 30),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEEEE),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Icon(
                        Icons.picture_as_pdf_rounded,
                        color: Color(0xFFD94343),
                        size: 31,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Open a PDF file',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF17213B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Choose a document from your phone, downloads, or a connected cloud storage provider.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: Color(0xFF68728A),
                      ),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton.icon(
                        onPressed: _opening ? null : _pickPdf,
                        icon: _opening
                            ? const SizedBox(
                          width: 19,
                          height: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                            : const Icon(Icons.folder_open_rounded),
                        label: Text(_opening ? 'Opening...' : 'Browse PDF files'),
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 26),
            const Text(
              'MADE FOR READING',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF8992A7),
              ),
            ),
            const SizedBox(height: 14),
            const _FeatureRow(
              icon: Icons.zoom_in_rounded,
              title: 'Zoom comfortably',
              subtitle: 'Pinch to zoom in and out of pages.',
            ),
            const SizedBox(height: 14),
            const _FeatureRow(
              icon: Icons.swap_vert_rounded,
              title: 'Smooth page scrolling',
              subtitle: 'Read long documents from beginning to end.',
            ),
            const SizedBox(height: 14),
            const _FeatureRow(
              icon: Icons.lock_outline_rounded,
              title: 'Your files stay on your device',
              subtitle: 'DocViewer does not upload your PDFs.',
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 45,
          height: 45,
          decoration: BoxDecoration(
            color: const Color(0xFFECEFFF),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: const Color(0xFF3157D5)),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF202A43),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF778198),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PdfReaderPage extends StatelessWidget {
  const PdfReaderPage({
    required this.filePath,
    required this.fileName,
    super.key,
  });

  final String filePath;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Close document',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      body: PdfViewer.file(
        filePath,
        params: const PdfViewerParams(
          pageDropShadow: BoxShadow(
            color: Color(0x26000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ),
      ),
    );
  }
}
