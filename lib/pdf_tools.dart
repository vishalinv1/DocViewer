import 'recent_files.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'annotate_page.dart';
import 'csv_view.dart';
import 'office_view.dart';
import 'read_aloud.dart';
import 'recycle_bin.dart';

// --------------------------------------------------
// 4. PDF READER PAGE
// --------------------------------------------------

class PdfReaderPage extends StatefulWidget {
  const PdfReaderPage({
    required this.filePath,
    required this.fileName,
    required this.documentUri,
    required this.onThemeChanged,
    this.recentFileId,
    super.key,
  });

  final String filePath;
  final String fileName;
  final String? documentUri;
  final ValueChanged<bool> onThemeChanged;
  final String? recentFileId;

  @override
  State<PdfReaderPage> createState() => _PdfReaderPageState();
}

class _PdfReaderPageState extends State<PdfReaderPage> {
  static const MethodChannel _channel =
  MethodChannel('com.docviewer.docviewer/document');

  late String fileName = widget.fileName;
  late String? documentUri = widget.documentUri;

  String get filePath => widget.filePath;

  bool get isCsv => filePath.toLowerCase().endsWith('.csv');
  bool get isPdf => filePath.toLowerCase().endsWith('.pdf');
  String get _extension =>
      filePath.substring(filePath.lastIndexOf('.')).toLowerCase();
  String _csvQuery = '';
  int _passwordAttempts = 0;
  bool _reading = false;
  Map<String, dynamic>? _officeContent;

  bool get isExcel =>
      _extension == '.xls' || _extension == '.xlsx' || _extension == '.xlsm';

  bool get isSheet => isCsv || isExcel;
  int? _decimals; // null shows numbers as they are.

  @override
  void initState() {
    super.initState();
    _loadDecimals();
    if (isPdf) _loadAnnotated();
  }

  // The annotated copy of this PDF, if there is one.
  String? _annotatedPath;
  bool _hideViewer = false;
  String get _pdfPath => _annotatedPath ?? filePath;

  Future<void> _loadAnnotated() async {
    _hideViewer = true;
    String? path;
    try {
      path = await AnnotationStore.latest(filePath);
    } catch (error) {
      debugPrint('DOCVIEWER: Annotation load error: $error');
    }
    if (mounted) {
      setState(() {
        _annotatedPath = path;
        _hideViewer = false;
      });
    }
  }

  Future<void> _annotate() async {
    if (_passwordAttempts > 0) {
      _showError(context, 'Password-protected PDFs cannot be annotated yet.');
      return;
    }
    if (_reading) _stopReading();
    if (_showSearch) _closeSearch();

    // Close the reader view while the file is being changed.
    setState(() => _hideViewer = true);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnotatePage(
          originalPath: filePath,
          currentPath: _pdfPath,
          fileName: fileName,
        ),
      ),
    );
    if (mounted) await _loadAnnotated();
  }

  Future<void> _loadDecimals() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getInt('excel_decimals');
    if (mounted && saved != null && saved >= 0) {
      setState(() => _decimals = saved);
      if (isExcel) _showNotice(_roundedText(saved));
    }
  }

  // Small reminder at the top that fades away by itself.
  String _notice = '';
  bool _noticeVisible = false;
  Timer? _noticeTimer;

  String _roundedText(int places) =>
      'Advanced filter on · rounded to $places '
          '${places == 1 ? 'decimal' : 'decimals'}';

  void _showNotice(String message) {
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _noticeVisible = true;
    });
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _noticeVisible = false);
    });
  }

  Widget _noticePill() {
    final colors = Theme.of(context).colorScheme;

    // Taps go through to the sheet underneath.
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _noticeVisible ? 1 : 0,
        duration: const Duration(milliseconds: 300),
        child: Center(
          child: Material(
            color: colors.inverseSurface,
            elevation: 4,
            shape: const StadiumBorder(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 16,
                    color: colors.onInverseSurface,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _notice,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onInverseSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // A small card under the three dots, in the top-right corner.
  Future<T?> _showCornerCard<T>(
      String title,
      IconData icon,
      Widget Function(BuildContext) content,
      ) {
    return showDialog<T>(
      context: context,
      barrierColor: Colors.black26,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;

        return Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.only(top: kToolbarHeight, right: 10),
            child: Material(
              color: colors.surfaceContainerHigh,
              elevation: 8,
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(
                width: 248,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(icon, size: 20, color: colors.primary),
                          const SizedBox(width: 8),
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      content(dialogContext),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // Advanced > Round off decimals.
  Future<void> _showAdvanced() async {
    final open = await _showCornerCard<bool>(
      'Advanced',
      Icons.tune_rounded,
          (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;

        return Material(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            title: const Text(
              'Round off decimals',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              _decimals == null ? 'Original' : '$_decimals decimal places',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.pop(dialogContext, true),
          ),
        );
      },
    );
    if (open != true || !mounted) return;

    // -1 means original.
    final choice = await _showCornerCard<int>(
      'Round off decimals',
      Icons.pin_rounded,
          (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;

        Widget option(int places, String label, double width) {
          final selected = (_decimals ?? -1) == places;

          return SizedBox(
            width: width,
            height: 40,
            child: Material(
              color: selected ? colors.primary : colors.surface,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.pop(dialogContext, places),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? colors.onPrimary : colors.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            option(-1, 'Original', 220),
            const SizedBox(height: 10),
            Text(
              'Decimal places',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var places = 0; places <= 6; places++)
                  option(places, '$places', 49),
              ],
            ),
          ],
        );
      },
    );
    if (choice == null || !mounted) return;

    setState(() => _decimals = choice < 0 ? null : choice);

    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt('excel_decimals', choice);
  }

  // Where each non-space character being read sits in the PDF.
  final List<(int page, PdfRect rect)> _letterBoxes = [];
  int _spokenPage = 0;
  List<PdfRect> _spokenBoxes = [];

  void _highlightWord(int before, int length) {
    if (!isPdf || !_viewerController.isReady) return;
    if (before >= _letterBoxes.length || length == 0) return;

    final page = _letterBoxes[before].$1;
    _spokenPage = page;
    _spokenBoxes = _letterBoxes
        .skip(before)
        .take(length)
        .where((letter) => letter.$1 == page)
        .map((letter) => letter.$2)
        .toList();
    _viewerController.invalidate();

    // Scroll so that the word stays on screen.
    _viewerController.ensureVisible(
      _viewerController.calcRectForRectInsidePage(
        pageNumber: page,
        rect: _spokenBoxes.first,
      ),
      margin: 40,
    );
  }

  void _stopReading() {
    _spokenBoxes = [];
    if (isPdf && _viewerController.isReady) _viewerController.invalidate();
    setState(() => _reading = false);
  }

  void _paintSpokenWord(Canvas canvas, Rect pageRect, PdfPage page) {
    if (page.pageNumber != _spokenPage) return;

    final paint = Paint()..color = const Color(0x66FFC400);
    Rect? word;

    for (final box in _spokenBoxes) {
      final letter = box.toRectInDocument(page: page, pageRect: pageRect);

      if (word == null) {
        word = letter;
      } else if (letter.top < word.bottom && letter.bottom > word.top) {
        word = word.expandToInclude(letter);
      } else {
        // The word continues on the next line.
        canvas.drawRect(word, paint);
        word = letter;
      }
    }

    if (word != null) canvas.drawRect(word.inflate(1), paint);
  }

  // Collects the text of the open file for Read aloud.
  Future<String> _textToRead() async {
    if (isPdf) {
      if (!_viewerController.isReady) throw Exception('PDF not ready');
      final start = _viewerController.pageNumber ?? 1;

      final text = await _viewerController.useDocument((document) async {
        final buffer = StringBuffer();
        _letterBoxes.clear();
        final space = RegExp(r'\s');
        for (final page in document.pages.skip(start - 1)) {
          final pageText = await page.loadStructuredText(ensureLoaded: true);
          final content = pageText.fullText;
          buffer.writeln(content);

          for (var i = 0; i < content.length; i++) {
            if (!space.hasMatch(content[i])) {
              _letterBoxes.add((page.pageNumber, pageText.charRects[i]));
            }
          }
        }
        return buffer.toString();
      });
      return text ?? '';
    }

    String table(Iterable<dynamic> rows) =>
        rows
            .where((row) => (row as List).any((cell) => cell != ''))
            .map((row) => (row as List).join(', '))
            .join('.\n\n');

    if (isCsv) {
      final bytes = await File(_pdfPath).readAsBytes();
      return table(parseCsv(utf8.decode(bytes, allowMalformed: true)));
    }

    final content = _officeContent;
    if (content == null) throw Exception('File not loaded yet');

    final paragraphs = content['paragraphs'] as List?;
    if (paragraphs != null) return paragraphs.join('\n\n');

    return (content['sheets'] as List)
        .map((sheet) => '${sheet['name']}.\n\n${table(sheet['rows'] as List)}')
        .join('.\n\n');
  }

  Future<String?> _askPdfPassword() async {
    if (!mounted) return null;
    return askPassword(context, wrong: _passwordAttempts++ > 0);
  }

  final _viewerController = PdfViewerController();
  late final PdfTextSearcher _searcher = PdfTextSearcher(_viewerController)
    ..addListener(_onSearchChanged);
  bool _showSearch = false;

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _closeSearch() {
    if (isPdf) _searcher.resetTextSearch();
    setState(() {
      _showSearch = false;
      _csvQuery = '';
    });
  }

  @override
  void dispose() {
    _searcher.removeListener(_onSearchChanged);
    _searcher.dispose();
    _noticeTimer?.cancel();
    super.dispose();
  }

  // Keeps the recent files list in step with the new name.
  Future<void> _updateRecent() async {
    if (widget.recentFileId == null) return;
    await RecentFiles.updateDetails(
      id: widget.recentFileId!,
      fileName: fileName,
      documentUri: documentUri,
    );
  }

  // Renames the original file on the phone.
  Future<void> _renamePdf(BuildContext context) async {
    var input = fileName.replaceFirst(
      RegExp(r'\.(pdf|csv|docx?|xls[xm]?|pptx?)$', caseSensitive: false),
      '',
    );

    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename file'),
        content: TextFormField(
          initialValue: input,
          autofocus: true,
          decoration: InputDecoration(suffixText: _extension),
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
        {'uri': documentUri, 'newName': '$newName$_extension'},
      );

      if (!mounted || renamed == null) return;

      setState(() {
        fileName = renamed['fileName'] as String;
        documentUri = renamed['uri'] as String;
      });
      await _updateRecent();
      if (context.mounted) _showError(context, 'Renamed to $fileName');
    } on PlatformException catch (error) {
      debugPrint('DOCVIEWER: Rename error: $error');
      if (error.code == 'read_only') {
        if (context.mounted) await _saveCopy(context, '$newName$_extension');
      } else if (context.mounted) {
        _showError(context, error.message ?? 'Unable to rename this file.');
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
        {'path': _pdfPath, 'newName': newName},
      );

      if (!mounted || saved == null) return;

      setState(() {
        fileName = saved['fileName'] as String;
        documentUri = saved['uri'] as String;
      });
      await _updateRecent();
      if (context.mounted) _showError(context, 'Saved as $fileName');
    } on PlatformException catch (error) {
      debugPrint('DOCVIEWER: Save copy error: $error');
      if (context.mounted) _showError(context, 'Unable to save a copy.');
    }
  }

  // Moves the file to the recycle bin, after confirmation.
  Future<void> _deletePdf(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete file?'),
        content: Text('"$fileName" will be moved to the Recycle bin.'),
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

    File? kept;
    try {
      // Keep a copy first, so nothing is lost if something goes wrong.
      final name = fileName.toLowerCase().endsWith(_extension)
          ? fileName
          : '$fileName$_extension';
      kept = await RecycleBin.add(_pdfPath, name);
      await _channel.invokeMethod('deleteDocument', {'uri': documentUri});

      if (widget.recentFileId != null) {
        try {
          await RecentFiles.remove(widget.recentFileId!);
        } catch (error) {
          debugPrint('DOCVIEWER: Recent cleanup error: $error');
        }
      }

      if (!context.mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Moved $fileName to Recycle bin')),
      );
    } catch (error) {
      debugPrint('DOCVIEWER: Delete error: $error');
      // The original is still there, so remove the extra copy.
      if (kept != null) await RecycleBin.remove(kept);
      if (!context.mounted) return;

      _showError(
        context,
        error is PlatformException && error.code == 'read_only'
            ? 'This file is read-only here. Open it with Browse files to delete it.'
            : 'Unable to delete this file.',
      );
    }
  }

  // Opens Android's share sheet with the current PDF.
  Future<void> _sharePdf(BuildContext context) async {
    try {
      final bytes = await File(_pdfPath).readAsBytes();
      final name = fileName.toLowerCase().endsWith(_extension)
          ? fileName
          : '$fileName$_extension';

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: const {
            '.pdf': 'application/pdf',
            '.csv': 'text/csv',
            '.doc': 'application/msword',
            '.docx':
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            '.ppt': 'application/vnd.ms-powerpoint',
            '.pptx':
            'application/vnd.openxmlformats-officedocument.presentationml.presentation',
            '.xls': 'application/vnd.ms-excel',
            '.xlsx':
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            '.xlsm': 'application/vnd.ms-excel.sheet.macroEnabled.12',
          }[_extension])],
          fileNameOverrides: [name],
        ),
      );
    } catch (error) {
      debugPrint('DOCVIEWER: Share error: $error');
      if (context.mounted) _showError(context, 'Unable to share this file.');
    }
  }

  // Opens Android's print dialog.
  Future<void> _printPdf(BuildContext context) async {
    try {
      await Printing.layoutPdf(
        name: fileName,
        dynamicLayout: false,
        onLayout: (_) => File(_pdfPath).readAsBytes(),
      );
    } catch (error) {
      debugPrint('DOCVIEWER: Print error: $error');
      if (context.mounted) _showError(context, 'Unable to print this file.');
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
        bottom: !_showSearch
            ? null
            : !isPdf
            ? PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search',
                suffixIcon: IconButton(
                  onPressed: _closeSearch,
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
              onChanged: (value) =>
                  setState(() => _csvQuery = value),
            ),
          ),
        )
            : PdfSearchBar(searcher: _searcher, onClose: _closeSearch),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: Badge(
              // Blue dot while rounding is on.
              isLabelVisible: isSheet && _decimals != null,
              backgroundColor: Colors.blue,
              smallSize: 10,
              child: const Icon(Icons.more_vert_rounded),
            ),
            onSelected: (value) {
              if (value == 'annotate') _annotate();
              if (value == 'read') setState(() => _reading = true);
              if (value == 'search') setState(() => _showSearch = true);
              if (value == 'page') {
                showGoToPageDialog(context, _viewerController);
              }
              if (value == 'rename') _renamePdf(context);
              if (value == 'delete') _deletePdf(context);
              if (value == 'share') _sharePdf(context);
              if (value == 'print') _printPdf(context);
              if (value == 'advanced') _showAdvanced();
            },
            itemBuilder: (menuContext) {
              return [
                if (isSheet)
                  const PopupMenuItem<String>(
                    value: 'advanced',
                    child: Row(
                      children: [
                        Icon(Icons.tune_rounded),
                        SizedBox(width: 12),
                        Text('Advanced'),
                      ],
                    ),
                  ),
                if (isPdf)
                  const PopupMenuItem<String>(
                    value: 'annotate',
                    child: Row(
                      children: [
                        Icon(Icons.draw_rounded),
                        SizedBox(width: 12),
                        Text('Annotate'),
                      ],
                    ),
                  ),
                const PopupMenuItem<String>(
                  value: 'read',
                  child: Row(
                    children: [
                      Icon(Icons.volume_up_rounded),
                      SizedBox(width: 12),
                      Text('Read aloud'),
                    ],
                  ),
                ),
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
                if (isPdf)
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
                if (isPdf)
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
      bottomNavigationBar: _reading
          ? SafeArea(
        top: false,
        child: ReadAloudBar(
          loadText: _textToRead,
          onClose: _stopReading,
          onWord: _highlightWord,
          showText: !isPdf,
        ),
      )
          : null,
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _viewer(),
            Positioned(top: 8, left: 16, right: 16, child: _noticePill()),
          ],
        ),
      ),
    );
  }

  // Picks the right viewer for the file type.
  Widget _viewer() {
    if (isCsv) {
      return CsvView(
        filePath: filePath,
        query: _csvQuery,
        decimals: _decimals,
      );
    }

    if (!isPdf) {
      return OfficeView(
        filePath: filePath,
        query: _csvQuery,
        onContent: (content) => _officeContent = content,
        decimals: _decimals,
      );
    }

    if (_hideViewer) return const Center(child: CircularProgressIndicator());

    return PdfViewer.file(
      _pdfPath,
      controller: _viewerController,
      passwordProvider: _askPdfPassword,
      firstAttemptByEmptyPassword: true,
      params: PdfViewerParams(
        pagePaintCallbacks: [
          _searcher.pageTextMatchPaintCallback,
          _paintSpokenWord,
        ],
        // Double-tap to zoom in and out.
        viewerOverlayBuilder: (context, size, handleLinkTap) => [
          PdfOverlayInteractionRegion(
            onDoubleTap: (details) {
              if (_viewerController.currentZoom >
                  _viewerController.minScale * 1.05) {
                // Already zoomed in: return to normal zoom.
                _viewerController.zoomDownOnLocalPosition(
                  localPosition: details.localPosition,
                );
              } else {
                // Normal zoom: zoom into the tapped area.
                _viewerController.zoomUpOnLocalPosition(
                  localPosition: details.localPosition,
                );
              }

              return true;
            },
            child: SizedBox(width: size.width, height: size.height),
          ),
        ],
        pageDropShadow: const BoxShadow(
          color: Color(0x26000000),
          blurRadius: 8,
          offset: Offset(0, 2),
        ),
      ),
    );
  }
}

// Search bar shown under the viewer's app bar.
class PdfSearchBar extends StatelessWidget implements PreferredSizeWidget {
  const PdfSearchBar({
    super.key,
    required this.searcher,
    required this.onClose,
  });

  final PdfTextSearcher searcher;
  final VoidCallback onClose;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  String get _status {
    final total = searcher.matches.length;
    if (total > 0) return '${(searcher.currentIndex ?? 0) + 1}/$total';
    if (searcher.isSearching) return '...';
    return searcher.pattern == null ? '' : 'No matches';
  }

  @override
  Widget build(BuildContext context) {
    final hasMatches = searcher.matches.isNotEmpty;

    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search in document',
                  border: InputBorder.none,
                ),
                onChanged: (text) {
                  if (text.isEmpty) {
                    searcher.resetTextSearch();
                  } else {
                    searcher.startTextSearch(text, caseInsensitive: true);
                  }
                },
              ),
            ),
            Text(_status),
            IconButton(
              tooltip: 'Previous match',
              onPressed: hasMatches ? () => searcher.goToPrevMatch() : null,
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
            ),
            IconButton(
              tooltip: 'Next match',
              onPressed: hasMatches ? () => searcher.goToNextMatch() : null,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
            IconButton(
              tooltip: 'Close search',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

// Asks for a page number and scrolls to it.
Future<void> showGoToPageDialog(
    BuildContext context,
    PdfViewerController controller,
    ) async {
  if (!controller.isReady) return;

  final pageCount = controller.pageCount;
  var input = '';

  final text = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Go to page'),
      content: TextField(
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(hintText: '1 - $pageCount'),
        onChanged: (value) => input = value,
        onSubmitted: (value) => Navigator.pop(dialogContext, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, input),
          child: const Text('Go'),
        ),
      ],
    ),
  );

  if (text == null || !context.mounted) return;

  final page = int.tryParse(text.trim());

  if (page == null || page < 1 || page > pageCount) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Enter a page from 1 to $pageCount.')),
    );
    return;
  }

  await controller.goToPage(pageNumber: page);
}

// Opens this app's page in the Play Store, or in the browser.
Future<void> rateApp(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final id = (await PackageInfo.fromPlatform()).packageName;

  for (final link in [
    'market://details?id=$id',
    'https://play.google.com/store/apps/details?id=$id',
  ]) {
    try {
      if (await launchUrl(
        Uri.parse(link),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (error) {
      debugPrint('DOCVIEWER: Rate app error: $error');
    }
  }

  messenger.showSnackBar(
    const SnackBar(content: Text('Unable to open the Play Store.')),
  );
}