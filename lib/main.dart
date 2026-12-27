import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pdf_tools.dart';
import 'recent_files.dart';
import 'recycle_bin.dart';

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
        foregroundColor: isDark ? Colors.white : const Color(0xFF17213B),
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark ? const Color(0xFF1A1E31) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: isDark ? const Color(0xFF2C3150) : const Color(0xFFE4E3F3),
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
      home: HomePage(isDarkMode: _isDarkMode, onThemeChanged: _setDarkMode),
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
  static const MethodChannel _documentChannel = MethodChannel(
    'com.docviewer.docviewer/document',
  );

  bool _opening = false;

  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  final List<Map<String, dynamic>> _incomingDocuments = [];

  bool _processingIncomingDocuments = false;

  List<RecentFile> _recentFiles = [];
  bool _loadingRecentFiles = true;

  @override
  void initState() {
    super.initState();

    debugPrint("DOCVIEWER_DART: HOME PAGE INITIALIZED");

    _documentChannel.setMethodCallHandler(_handleNativeCall);

    _loadRecentFiles();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint("DOCVIEWER_DART: POST FRAME CALLBACK");
      _getInitialDocuments();
    });
  }

  // --------------------------------------------------
  // RECENT FILES
  // --------------------------------------------------

  Future<void> _loadRecentFiles() async {
    try {
      final files = await RecentFiles.getAll();

      if (!mounted) return;

      setState(() {
        _recentFiles = files.take(5).toList();
        _loadingRecentFiles = false;
      });
    } catch (error) {
      debugPrint('DOCVIEWER: Recent files error: $error');

      if (mounted) {
        setState(() {
          _loadingRecentFiles = false;
        });
      }
    }
  }

  Future<void> _removeRecentFile(RecentFile file) async {
    try {
      await RecentFiles.remove(file.id);
      await _loadRecentFiles();

      if (mounted) {
        _showMessage('Removed from Recent Files.');
      }
    } catch (error) {
      debugPrint('DOCVIEWER: Remove recent error: $error');

      if (mounted) {
        _showMessage('Unable to remove this recent file.');
      }
    }
  }

  Future<void> _openRecentFile(RecentFile recent) async {
    if (_opening) return;

    final file = File(recent.path);

    if (!await file.exists()) {
      await RecentFiles.remove(recent.id);
      await _loadRecentFiles();

      if (mounted) {
        _showMessage('This document is no longer available.');
      }
      return;
    }

    await RecentFiles.touch(recent.id);
    await _loadRecentFiles();

    if (!mounted) return;

    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfReaderPage(
            filePath: recent.path,
            fileName: recent.fileName,
            documentUri: recent.documentUri,
            recentFileId: recent.id,
            onThemeChanged: widget.onThemeChanged,
          ),
        ),
      );

      await _loadRecentFiles();
    } catch (error, stackTrace) {
      debugPrint('DOCVIEWER: Recent file opening error: $error');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        _showMessage('Unable to open this document.');
      }
    }
  }

  Future<void> _showAllRecentFiles() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecentFilesPage(onOpen: _openRecentFile),
      ),
    );

    await _loadRecentFiles();
  }

  // --------------------------------------------------
  // RECEIVE DOCUMENTS FROM ANDROID
  // --------------------------------------------------

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    debugPrint('DOCVIEWER: Native method: ${call.method}');
    debugPrint('DOCVIEWER: Arguments: ${call.arguments}');

    if (call.method == 'onDocumentReceived') {
      final document = Map<String, dynamic>.from(call.arguments as Map);

      _enqueueIncomingDocument(document);
    }

    return null;
  }

  Future<void> _getInitialDocuments() async {
    try {
      debugPrint("DOCVIEWER_DART: REQUESTING PENDING DOCUMENTS");

      final documents = await _documentChannel.invokeMethod<List<dynamic>>(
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
          _enqueueIncomingDocument(Map<String, dynamic>.from(item));
        }
      }
    } catch (error, stackTrace) {
      debugPrint("DOCVIEWER_DART: CHANNEL ERROR: $error");
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  void _enqueueIncomingDocument(Map<String, dynamic> document) {
    if (!mounted) return;

    debugPrint("DOCVIEWER_DART: DOCUMENT ADDED TO QUEUE: $document");

    _incomingDocuments.add(document);
    _processIncomingDocuments();
  }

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

  Future<void> _openIncomingDocument(Map<String, dynamic> document) async {
    if (!mounted) return;

    final path = document['path'] as String?;
    final fileName = document['fileName'] as String? ?? 'document.pdf';
    final documentUri = document['uri'] as String?;

    if (path == null || path.isEmpty) {
      _showMessage('Received document has an invalid file path.');
      return;
    }

    try {
      final file = File(path);

      if (!await file.exists()) {
        _showMessage('Received document could not be found.');
        return;
      }

      debugPrint('DOCVIEWER: Opening $fileName');
      debugPrint('DOCVIEWER: File path = $path');

      // Save a persistent private copy before opening the reader.
      final recent = await RecentFiles.addOrUpdate(
        sourcePath: path,
        fileName: fileName,
        documentUri: documentUri,
      );

      if (!mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfReaderPage(
            filePath: recent.path,
            fileName: recent.fileName,
            documentUri: recent.documentUri,
            recentFileId: recent.id,
            onThemeChanged: widget.onThemeChanged,
          ),
        ),
      );

      await _loadRecentFiles();
    } catch (error, stackTrace) {
      debugPrint('DOCVIEWER: Document opening error: $error');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        _showMessage('Unable to open the received document.');
      }
    }
  }

  // --------------------------------------------------
  // PICK FILE
  // --------------------------------------------------

  Future<void> _pickPdf() async {
    if (_opening) return;

    setState(() => _opening = true);

    try {
      final document = await _documentChannel.invokeMapMethod<String, dynamic>(
        'pickPdf',
      );

      if (!mounted || document == null) return;

      await _openIncomingDocument(document);
    } catch (error) {
      debugPrint('DOCVIEWER: File picker error: $error');

      if (mounted) {
        _showMessage('Unable to open. Choose a supported file.');
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
      }
    }
  }

  // --------------------------------------------------
  // SNACKBAR
  // --------------------------------------------------

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
              if (value == 'theme') {
                widget.onThemeChanged(!widget.isDarkMode);
              }

              if (value == 'bin') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RecycleBinPage(),
                  ),
                );
              }

              if (value == 'rate') {
                rateApp(context);
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'theme',
                child: Row(
                  children: [
                    Icon(Icons.dark_mode_rounded, color: colors.primary),
                    const SizedBox(width: 14),
                    const Expanded(child: Text('Dark mode')),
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
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              );
            },
          ),
        ),
      ),

      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            // BROWSE CARD
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: _brandGradient,
                borderRadius: BorderRadius.circular(25),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x405B4BDB),
                    blurRadius: 22,
                    offset: Offset(0, 8),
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
                      fontSize: 24,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Open and edit files from your phone, downloads or cloud storage.',
                    style: TextStyle(
                      color: Color(0xE6FFFFFF),
                      height: 1.4,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _opening ? null : _pickPdf,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: Text(_opening ? 'Opening...' : 'Browse files'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF3F32B5),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // SUPPORTED FILES
            const _SectionTitle('SUPPORTED FILES'),
            _supportedFilesRow(),

            const SizedBox(height: 24),

            // RECENT FILES
            Row(
              children: [
                const Expanded(child: _SectionTitle('RECENT FILES')),
                TextButton(
                  onPressed: _showAllRecentFiles,
                  child: const Text('See all'),
                ),
              ],
            ),

            const SizedBox(height: 4),

            if (_loadingRecentFiles)
              const Padding(
                padding: EdgeInsets.all(22),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_recentFiles.isEmpty)
              _emptyRecentFiles()
            else
              ..._recentFiles.map((file) => _recentFileCard(file)),
          ],
        ),
      ),
    );
  }

  Widget _supportedFilesRow() {
    const types = [
      ('PDF', Icons.picture_as_pdf_rounded, Color(0xFFE5484D)),
      ('Word', Icons.description_rounded, Color(0xFF2F6FE4)),
      ('Excel', Icons.table_chart_rounded, Color(0xFF1F9D57)),
      ('Slides', Icons.slideshow_rounded, Color(0xFFE8710A)),
      ('CSV', Icons.grid_on_rounded, Color(0xFF0E9AA7)),
    ];

    return Row(
      children: [
        for (final type in types)
          Expanded(
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: type.$3.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(type.$2, color: type.$3, size: 22),
                ),
                const SizedBox(height: 6),
                Text(
                  type.$1,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _emptyRecentFiles() {
    final colors = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(
          children: [
            Icon(
              Icons.history_rounded,
              size: 34,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 9),
            const Text(
              'No recent files yet',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Documents you open will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recentFileCard(RecentFile file) {
    final style = _fileStyle(file.fileName);
    final colors = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        contentPadding: const EdgeInsets.only(
          left: 13,
          right: 4,
          top: 2,
          bottom: 2,
        ),
        leading: Container(
          width: 43,
          height: 43,
          decoration: BoxDecoration(
            color: style.$3.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(style.$2, color: style.$3),
        ),
        title: Text(
          file.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          _formatRecentDate(file.lastOpened),
          style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
        ),
        onTap: () => _openRecentFile(file),
        trailing: IconButton(
          tooltip: 'Remove from recent files',
          icon: Icon(
            Icons.close_rounded,
            size: 19,
            color: colors.onSurfaceVariant,
          ),
          onPressed: () => _removeRecentFile(file),
        ),
      ),
    );
  }
}

// --------------------------------------------------
// 3. RECENT FILES PAGE
// --------------------------------------------------

class RecentFilesPage extends StatefulWidget {
  const RecentFilesPage({super.key, required this.onOpen});

  final Future<void> Function(RecentFile file) onOpen;

  @override
  State<RecentFilesPage> createState() => _RecentFilesPageState();
}

class _RecentFilesPageState extends State<RecentFilesPage> {
  List<RecentFile> _files = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  Future<void> _loadFiles() async {
    final files = await RecentFiles.getAll();

    if (!mounted) return;

    setState(() {
      _files = files;
      _loading = false;
    });
  }

  Future<void> _removeFile(RecentFile file) async {
    await RecentFiles.remove(file.id);
    await _loadFiles();
  }

  Future<void> _clearAll() async {
    if (_files.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear recent files?'),
        content: const Text(
          'This removes all entries and their private copies from Recent Files. '
          'Your original documents will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await RecentFiles.clearAll();
    await _loadFiles();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Recent Files',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (_files.isNotEmpty)
            TextButton(onPressed: _clearAll, child: const Text('Clear all')),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _files.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 55,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'No recent files',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Your recently opened documents will appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _files.length,
              separatorBuilder: (_, __) => const SizedBox(height: 3),
              itemBuilder: (context, index) {
                final file = _files[index];
                final style = _fileStyle(file.fileName);

                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(
                      left: 14,
                      right: 5,
                      top: 3,
                      bottom: 3,
                    ),
                    leading: Container(
                      width: 45,
                      height: 45,
                      decoration: BoxDecoration(
                        color: style.$3.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(style.$2, color: style.$3),
                    ),
                    title: Text(
                      file.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _formatRecentDate(file.lastOpened),
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    onTap: () async {
                      await widget.onOpen(file);
                      await _loadFiles();
                    },
                    trailing: IconButton(
                      tooltip: 'Remove from recent files',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => _removeFile(file),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

// --------------------------------------------------
// 4. SHARED HELPERS
// --------------------------------------------------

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
      padding: const EdgeInsets.only(left: 4, bottom: 10),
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

(String, IconData, Color) _fileStyle(String fileName) {
  final extension = fileName.split('.').last.toLowerCase();

  switch (extension) {
    case 'pdf':
      return ('PDF', Icons.picture_as_pdf_rounded, const Color(0xFFE5484D));

    case 'doc':
    case 'docx':
      return ('Word', Icons.description_rounded, const Color(0xFF2F6FE4));

    case 'xls':
    case 'xlsx':
      return ('Excel', Icons.table_chart_rounded, const Color(0xFF1F9D57));

    case 'ppt':
    case 'pptx':
      return ('Slides', Icons.slideshow_rounded, const Color(0xFFE8710A));

    case 'csv':
      return ('CSV', Icons.grid_on_rounded, const Color(0xFF0E9AA7));

    default:
      return ('File', Icons.insert_drive_file_rounded, const Color(0xFF777777));
  }
}

String _formatRecentDate(int timestamp) {
  if (timestamp <= 0) return 'Recently opened';

  final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
  final now = DateTime.now();

  final difference = now.difference(date);

  if (difference.inMinutes < 1) {
    return 'Just now';
  }

  if (difference.inHours < 1) {
    return '${difference.inMinutes} min ago';
  }

  if (difference.inDays < 1) {
    return '${difference.inHours} hr ago';
  }

  if (date.year == now.year &&
      date.month == now.month &&
      date.day == now.day - 1) {
    return 'Yesterday';
  }

  return '${date.day}/${date.month}/${date.year}';
}
