import 'dart:io';

import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'pdf_tools.dart';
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
    const seed = Color(0xFF3157D5);

    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
      ),
      scaffoldBackgroundColor: isDark
          ? const Color(0xFF101522)
          : const Color(0xFFF7F8FC),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark
            ? const Color(0xFF101522)
            : const Color(0xFFF7F8FC),
        foregroundColor:
        isDark ? Colors.white : const Color(0xFF17213B),
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark
            ? const Color(0xFF1B2435)
            : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: isDark
                ? const Color(0xFF303B50)
                : const Color(0xFF072F89),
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
          'Unable to open PDF. Please try another file.',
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
            const Icon(
              Icons.picture_as_pdf_rounded,
              color: Color(0xFFD94343),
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
          PopupMenuButton<void>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert_rounded),
            itemBuilder: (context) => [
              PopupMenuItem<void>(
                enabled: false,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: StatefulBuilder(
                  builder: (context, setMenuState) {
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Dark mode'),
                        const SizedBox(width: 18),
                        Switch.adaptive(
                          value: widget.isDarkMode,
                          onChanged: (value) {
                            widget.onThemeChanged(value);
                            setMenuState(() {});
                          },
                        ),
                      ],
                    );
                  },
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
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
          children: [
            Text(
              'Your documents\nbeautifully simple.',
              style: TextStyle(
                fontSize: 31,
                height: 1.16,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.0,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Open and read PDF files stored on your device.',
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 30),

            // PDF CARD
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
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        Icons.picture_as_pdf_rounded,
                        color: colors.onErrorContainer,
                        size: 31,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Open a PDF file',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Choose a document from your phone, downloads, or a connected cloud storage provider.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: colors.onSurfaceVariant,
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
                            : const Icon(
                          Icons.folder_open_rounded,
                        ),
                        label: Text(
                          _opening ? 'Opening...' : 'Browse PDF files',
                        ),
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

            Text(
              'MADE FOR READING',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w800,
                color: colors.onSurfaceVariant,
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

// --------------------------------------------------
// 4. PDF READER PAGE
// --------------------------------------------------

class PdfReaderPage extends StatefulWidget {
  const PdfReaderPage({
    required this.filePath,
    required this.fileName,
    required this.documentUri,
    required this.onThemeChanged,
    super.key,
  });

  final String filePath;
  final String fileName;
  final String? documentUri;
  final ValueChanged<bool> onThemeChanged;

  @override
  State<PdfReaderPage> createState() => _PdfReaderPageState();
}

class _PdfReaderPageState extends State<PdfReaderPage> {
  static const MethodChannel _channel =
  MethodChannel('com.docviewer.docviewer/document');

  late String fileName = widget.fileName;
  late String? documentUri = widget.documentUri;

  String get filePath => widget.filePath;

  final _viewerController = PdfViewerController();
  late final PdfTextSearcher _searcher = PdfTextSearcher(_viewerController)
    ..addListener(_onSearchChanged);
  bool _showSearch = false;

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _closeSearch() {
    _searcher.resetTextSearch();
    setState(() => _showSearch = false);
  }

  @override
  void dispose() {
    _searcher.removeListener(_onSearchChanged);
    _searcher.dispose();
    super.dispose();
  }

  // Renames the original file on the phone.
  Future<void> _renamePdf(BuildContext context) async {
    var input = fileName.replaceFirst(
      RegExp(r'\.pdf$', caseSensitive: false),
      '',
    );

    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename PDF'),
        content: TextFormField(
          initialValue: input,
          autofocus: true,
          decoration: const InputDecoration(suffixText: '.pdf'),
          onChanged: (value) => input = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, input.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );

    if (newName == null || !context.mounted) return;

    if (newName.isEmpty || newName.contains('/')) {
      _showError(context, 'Enter a valid file name.');
      return;
    }

    try {
      final renamed = await _channel.invokeMapMethod<String, dynamic>(
        'renameDocument',
        {'uri': documentUri, 'newName': '$newName.pdf'},
      );

      if (!mounted || renamed == null) return;

      setState(() {
        fileName = renamed['fileName'] as String;
        documentUri = renamed['uri'] as String;
      });
      if (context.mounted) _showError(context, 'Renamed to $fileName');
    } on PlatformException catch (error) {
      debugPrint('DOCVIEWER: Rename error: $error');
      if (error.code == 'read_only') {
        if (context.mounted) await _saveCopy(context, '$newName.pdf');
      } else if (context.mounted) {
        _showError(context, error.message ?? 'Unable to rename this PDF.');
      }
    }
  }

  // Read-only files (WhatsApp etc.) can only be saved as a renamed copy.
  Future<void> _saveCopy(BuildContext context, String newName) async {
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('File is read-only'),
        content: Text(
          'The app that opened this file does not allow renaming it. '
              'Save a copy as "$newName" instead? The original stays unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save copy'),
          ),
        ],
      ),
    );

    if (save != true) return;

    try {
      final saved = await _channel.invokeMapMethod<String, dynamic>(
        'saveCopy',
        {'path': filePath, 'newName': newName},
      );

      if (!mounted || saved == null) return;

      setState(() {
        fileName = saved['fileName'] as String;
        documentUri = saved['uri'] as String;
      });
      if (context.mounted) _showError(context, 'Saved as $fileName');
    } on PlatformException catch (error) {
      debugPrint('DOCVIEWER: Save copy error: $error');
      if (context.mounted) _showError(context, 'Unable to save a copy.');
    }
  }

  // Permanently deletes the file from the phone, after confirmation.
  Future<void> _deletePdf(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete PDF?'),
        content: Text('"$fileName" will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    try {
      await _channel.invokeMethod('deleteDocument', {'uri': documentUri});

      if (!context.mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted $fileName')),
      );
    } on PlatformException catch (error) {
      debugPrint('DOCVIEWER: Delete error: $error');
      if (!context.mounted) return;

      _showError(
        context,
        error.code == 'read_only'
            ? 'This file is read-only here. Open it with Browse PDF files to delete it.'
            : 'Unable to delete this PDF.',
      );
    }
  }

  // Opens Android's share sheet with the current PDF.
  Future<void> _sharePdf(BuildContext context) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final name = fileName.toLowerCase().endsWith('.pdf')
          ? fileName
          : '$fileName.pdf';

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'application/pdf')],
          fileNameOverrides: [name],
        ),
      );
    } catch (error) {
      debugPrint('DOCVIEWER: Share error: $error');
      if (context.mounted) _showError(context, 'Unable to share this PDF.');
    }
  }

  // Opens Android's print dialog.
  Future<void> _printPdf(BuildContext context) async {
    try {
      await Printing.layoutPdf(
        name: fileName,
        dynamicLayout: false,
        onLayout: (_) => File(filePath).readAsBytes(),
      );
    } catch (error) {
      debugPrint('DOCVIEWER: Print error: $error');
      if (context.mounted) _showError(context, 'Unable to print this PDF.');
    }
  }

  void _showError(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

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
        bottom: _showSearch
            ? PdfSearchBar(searcher: _searcher, onClose: _closeSearch)
            : null,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              if (value == 'search') setState(() => _showSearch = true);
              if (value == 'page') {
                showGoToPageDialog(context, _viewerController);
              }
              if (value == 'rename') _renamePdf(context);
              if (value == 'delete') _deletePdf(context);
              if (value == 'share') _sharePdf(context);
              if (value == 'print') _printPdf(context);
            },
            itemBuilder: (menuContext) {
              var darkMode = Theme.of(context).brightness == Brightness.dark;

              return [
                const PopupMenuItem<String>(
                  value: 'search',
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded),
                      SizedBox(width: 12),
                      Text('Search'),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'page',
                  child: Row(
                    children: [
                      Icon(Icons.find_in_page_rounded),
                      SizedBox(width: 12),
                      Text('Go to page'),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'rename',
                  child: Row(
                    children: [
                      Icon(Icons.edit_rounded),
                      SizedBox(width: 12),
                      Text('Rename'),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'share',
                  child: Row(
                    children: [
                      Icon(Icons.share_rounded),
                      SizedBox(width: 12),
                      Text('Share'),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'print',
                  child: Row(
                    children: [
                      Icon(Icons.print_rounded),
                      SizedBox(width: 12),
                      Text('Print'),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline_rounded),
                      SizedBox(width: 12),
                      Text('Delete'),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem<String>(
                  enabled: false,
                  child: StatefulBuilder(
                    builder: (_, setMenuState) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Dark mode'),
                          const SizedBox(width: 18),
                          Switch.adaptive(
                            value: darkMode,
                            onChanged: (value) {
                              widget.onThemeChanged(value);
                              setMenuState(() => darkMode = value);
                            },
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ];
            },
          ),
          IconButton(
            tooltip: 'Close document',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      body: PdfViewer.file(
        filePath,
        controller: _viewerController,
        params: PdfViewerParams(
          pagePaintCallbacks: [_searcher.pageTextMatchPaintCallback],
          pageDropShadow: const BoxShadow(
            color: Color(0x26000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ),
      ),
    );
  }
}