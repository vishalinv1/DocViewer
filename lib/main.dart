import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'pdf_tools.dart';
import 'recycle_bin.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  debugPrint("DOCVIEWER_DART: MAIN STARTED");
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DocViewerApp());
}

// --------------------------------------------------
// 1. MAIN APP
// --------------------------------------------------

class DocViewerApp extends StatefulWidget {
  const DocViewerApp({super.key});

  @override
  State<DocViewerApp> createState() => _DocViewerAppState();
}

class _DocViewerAppState extends State<DocViewerApp> {
  static const String _themePreferenceKey = 'is_dark_mode';
  bool _isDarkMode = false;

  @override
  void initState() {
    super.initState();
    _loadThemePreference();
  }

  Future<void> _loadThemePreference() async {
    final preferences = await SharedPreferences.getInstance();
    final savedDarkMode = preferences.getBool(_themePreferenceKey) ?? false;

    if (!mounted) return;

    setState(() {
      _isDarkMode = savedDarkMode;
    });
  }

  Future<void> _setDarkMode(bool value) async {
    setState(() {
      _isDarkMode = value;
    });

    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_themePreferenceKey, value);
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    const seed = Color(0xFF5B4BDB);

    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
      ),
      scaffoldBackgroundColor: isDark
          ? const Color(0xFF0F1220)
          : const Color(0xFFF4F4FB),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark
            ? const Color(0xFF0F1220)
            : const Color(0xFFF4F4FB),
        foregroundColor:
        isDark ? Colors.white : const Color(0xFF17213B),
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark
            ? const Color(0xFF1A1E31)
            : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: isDark
                ? const Color(0xFF2C3150)
                : const Color(0xFFE4E3F3),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DocViewer',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      home: HomePage(
        isDarkMode: _isDarkMode,
        onThemeChanged: _setDarkMode,
      ),
    );
  }
}

// --------------------------------------------------
// 2. HOME PAGE
// --------------------------------------------------

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.isDarkMode,
    required this.onThemeChanged,
  });

  final bool isDarkMode;
  final ValueChanged<bool> onThemeChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const MethodChannel _documentChannel =
  MethodChannel('com.docviewer.docviewer/document');

  bool _opening = false;

  // App version from pubspec.yaml.
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  // Incoming document queue.
  final List<Map<String, dynamic>> _incomingDocuments = [];

  bool _processingIncomingDocuments = false;

  @override
  void initState() {
    super.initState();

    debugPrint("DOCVIEWER_DART: HOME PAGE INITIALIZED");

    _documentChannel.setMethodCallHandler(_handleNativeCall);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint("DOCVIEWER_DART: POST FRAME CALLBACK");
      _getInitialDocuments();
    });
  }

  // --------------------------------------------------
  // RECEIVE DOCUMENTS FROM ANDROID
  // --------------------------------------------------

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    debugPrint('DOCVIEWER: Native method: ${call.method}');
    debugPrint('DOCVIEWER: Arguments: ${call.arguments}');

    if (call.method == 'onDocumentReceived') {
      final document =
      Map<String, dynamic>.from(call.arguments as Map);

      _enqueueIncomingDocument(document);
    }

    return null;
  }

  // Get documents received before Flutter was ready.

  Future<void> _getInitialDocuments() async {
    try {
      debugPrint("DOCVIEWER_DART: REQUESTING PENDING DOCUMENTS");

      final documents =
      await _documentChannel.invokeMethod<List<dynamic>>(
        'getPendingDocuments',
      );

      debugPrint("DOCVIEWER_DART: METHOD CHANNEL RESPONSE: $documents");

      if (!mounted) return;

      if (documents == null || documents.isEmpty) {
        debugPrint("DOCVIEWER_DART: NO PENDING DOCUMENTS");
        return;
      }

      for (final item in documents) {
        debugPrint("DOCVIEWER_DART: RECEIVED DOCUMENT: $item");

        if (item is Map) {
          _enqueueIncomingDocument(
            Map<String, dynamic>.from(item),
          );
        }
      }
    } catch (error, stackTrace) {
      debugPrint("DOCVIEWER_DART: CHANNEL ERROR: $error");
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  // Add each incoming document to the queue.
  void _enqueueIncomingDocument(
      Map<String, dynamic> document,
      ) {
    if (!mounted) return;
    debugPrint("DOCVIEWER_DART: DOCUMENT ADDED TO QUEUE: $document");

    _incomingDocuments.add(document);
    _processIncomingDocuments();
  }

  // Process documents one by one.
  Future<void> _processIncomingDocuments() async {
    if (_processingIncomingDocuments || !mounted) return;

    _processingIncomingDocuments = true;

    try {
      while (_incomingDocuments.isNotEmpty && mounted) {
        final document = _incomingDocuments.removeAt(0);

        await _openIncomingDocument(document);
      }
    } finally {
      _processingIncomingDocuments = false;

      if (_incomingDocuments.isNotEmpty && mounted) {
        _processIncomingDocuments();
      }
    }
  }

  // --------------------------------------------------
  // OPEN INCOMING DOCUMENT
  // --------------------------------------------------

  Future<void> _openIncomingDocument(
      Map<String, dynamic> document,
      ) async {
    if (!mounted) return;

    final path = document['path'] as String?;
    final fileName =
        document['fileName'] as String? ?? 'document.pdf';

    if (path == null || path.isEmpty) {
      _showMessage('Received PDF has an invalid file path.');
      return;
    }

    try {
      final file = File(path);

      if (!await file.exists()) {
        _showMessage('Received PDF file could not be found.');
        return;
      }

      debugPrint('DOCVIEWER: Opening $fileName');
      debugPrint('DOCVIEWER: File path = $path');

      if (!mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfReaderPage(
            filePath: path,
            fileName: fileName,
            documentUri: document['uri'] as String?,
            onThemeChanged: widget.onThemeChanged,
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('DOCVIEWER: PDF opening error: $error');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        _showMessage('Unable to open the received PDF.');
      }
    }
  }

  // --------------------------------------------------
  // PICK PDF
  // --------------------------------------------------

  Future<void> _pickPdf() async {
    if (_opening) return;

    setState(() => _opening = true);

    try {
      final document = await _documentChannel
          .invokeMapMethod<String, dynamic>('pickPdf');

      if (!mounted || document == null) return;

      await _openIncomingDocument(document);
    } catch (error) {
      debugPrint('DOCVIEWER: File picker error: $error');

      if (mounted) {
        _showMessage(
          'Unable to open. Choose a supported file.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
      }
    }
  }

  // --------------------------------------------------
  // SNACKBAR MESSAGE
  // --------------------------------------------------

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message)),
      );
  }

  // --------------------------------------------------
  // HOME UI
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.asset('assets/icon.png', width: 34, height: 34),
            ),
            const SizedBox(width: 10),
            const Text(
              'DocViewer',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert_rounded),
            position: PopupMenuPosition.under,
            constraints: const BoxConstraints(minWidth: 230),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            onSelected: (value) {
              if (value == 'theme') widget.onThemeChanged(!widget.isDarkMode);
              if (value == 'bin') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RecycleBinPage(),
                  ),
                );
              }
              if (value == 'rate') rateApp(context);
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'theme',
                child: Row(
                  children: [
                    Icon(Icons.dark_mode_rounded, color: colors.primary),
                    const SizedBox(width: 14),
                    const Expanded(child: Text('Dark mode')),
                    // Tapping anywhere on the row changes the theme.
                    IgnorePointer(
                      child: Transform.scale(
                        scale: 0.8,
                        child: Switch(
                          value: widget.isDarkMode,
                          onChanged: (_) {},
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'bin',
                child: Row(
                  children: [
                    Icon(Icons.recycling_rounded, color: colors.primary),
                    const SizedBox(width: 14),
                    const Text('Recycle bin'),
                  ],
                ),
              ),
              // Rate app always stays last.
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'rate',
                child: Row(
                  children: [
                    Icon(Icons.star_rounded, color: colors.primary),
                    const SizedBox(width: 14),
                    const Text('Rate app'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FutureBuilder<PackageInfo>(
            future: _packageInfo,
            builder: (context, snapshot) {
              final version = snapshot.data?.version;

              return Text(
                version == null ? '' : 'Version $version',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                ),
              );
            },
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            // Main card with the Browse button.
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: _brandGradient,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x405B4BDB),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'All your documents,\none simple app.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 27,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Open files from your phone, downloads or cloud storage.',
                    style: TextStyle(color: Color(0xE6FFFFFF), height: 1.45),
                  ),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: _opening ? null : _pickPdf,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: Text(_opening ? 'Opening...' : 'Browse files'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF3F32B5),
                      textStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            const _SectionTitle('SUPPORTED FILES'),
            LayoutBuilder(
              builder: (context, box) {
                final width = (box.maxWidth - 20) / 3;

                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final type in const [
                      ('PDF', Icons.picture_as_pdf_rounded, Color(0xFFE5484D)),
                      ('Word', Icons.description_rounded, Color(0xFF2F6FE4)),
                      ('Excel', Icons.table_chart_rounded, Color(0xFF1F9D57)),
                      ('Slides', Icons.slideshow_rounded, Color(0xFFE8710A)),
                      ('CSV', Icons.grid_on_rounded, Color(0xFF0E9AA7)),
                    ])
                      SizedBox(
                        width: width,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Column(
                              children: [
                                CircleAvatar(
                                  backgroundColor:
                                  type.$3.withValues(alpha: 0.14),
                                  child: Icon(type.$2, color: type.$3),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  type.$1,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 26),
            const _SectionTitle('WHAT YOU CAN DO'),
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  children: [
                    _FeatureRow(
                      icon: Icons.volume_up_rounded,
                      title: 'Listen to your files',
                      subtitle: 'Read aloud with speeds up to 2x.',
                    ),
                    SizedBox(height: 14),
                    _FeatureRow(
                      icon: Icons.search_rounded,
                      title: 'Find things fast',
                      subtitle: 'Search inside PDFs and documents.',
                    ),
                    SizedBox(height: 14),
                    _FeatureRow(
                      icon: Icons.edit_note_rounded,
                      title: 'Manage your files',
                      subtitle: 'Share, rename or delete.',
                    ),
                    SizedBox(height: 14),
                    _FeatureRow(
                      icon: Icons.lock_outline_rounded,
                      title: 'Your files stay on your device',
                      subtitle: 'DocViewer does not upload your files.',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _brandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF4338CA), Color(0xFF7C3AED)],
);

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 1.5,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

// --------------------------------------------------
// 3. FEATURE ROW
// --------------------------------------------------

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
    final colors = Theme.of(context).colorScheme;

    return Row(
      children: [
        Container(
          width: 45,
          height: 45,
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            icon,
            color: colors.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}