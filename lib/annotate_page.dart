import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:paperlet/paperlet.dart';
import 'package:path_provider/path_provider.dart';

// FNV-1a fingerprint, so the same PDF is recognised when reopened.
String _fingerprint(Uint8List bytes) {
  var hash = 0xcbf29ce484222325;
  for (final byte in bytes) {
    hash = (hash ^ byte) * 0x100000001b3;
  }
  return '${bytes.length}_${hash.toRadixString(16)}';
}

// Annotated copies are private to the app. The original is never changed.
class AnnotationStore {
  static Future<Directory> _folder(String original) async {
    final root = await getApplicationSupportDirectory();
    final key = await compute(_fingerprint, await File(original).readAsBytes());
    return Directory('${root.path}/annotations/$key').create(recursive: true);
  }

  static Future<List<File>> _copies(Directory folder) async {
    final files = await folder
        .list()
        .where((e) => e is File)
        .cast<File>()
        .toList();
    return files..sort((a, b) => a.path.compareTo(b.path));
  }

  static Future<String?> latest(String original) async {
    final files = await _copies(await _folder(original));
    return files.isEmpty ? null : files.last.path;
  }

  static Future<String> newPath(String original) async {
    final folder = await _folder(original);
    return '${folder.path}/${DateTime.now().millisecondsSinceEpoch}.pdf';
  }

  // Deletes every copy except the one to keep.
  static Future<void> prune(String original, {String? keep}) async {
    for (final file in await _copies(await _folder(original))) {
      if (file.path != keep) await file.delete();
    }
  }
}

class AnnotatePage extends StatefulWidget {
  const AnnotatePage({
    super.key,
    required this.originalPath,
    required this.currentPath,
    required this.fileName,
  });

  final String originalPath;
  final String currentPath;
  final String fileName;

  @override
  State<AnnotatePage> createState() => _AnnotatePageState();
}

class _AnnotatePageState extends State<AnnotatePage> {
  static const _channel = MethodChannel('com.docviewer.docviewer/document');

  static const _colors = [
    Color(0xFFFFC400),
    Color(0xFFE53935),
    Color(0xFF1E88E5),
    Color(0xFF43A047),
    Color(0xFF000000),
  ];

  static const _tools = [
    (PaperletTool.pan, Icons.pan_tool_alt_rounded, 'Move'),
    (PaperletTool.highlight, Icons.border_color_rounded, 'Highlight'),
    (PaperletTool.underline, Icons.format_underline_rounded, 'Underline'),
    (PaperletTool.ink, Icons.gesture_rounded, 'Draw'),
    (PaperletTool.note, Icons.sticky_note_2_rounded, 'Note'),
    (PaperletTool.select, Icons.ads_click_rounded, 'Select'),
    (PaperletTool.eraser, Icons.auto_fix_normal_rounded, 'Erase'),
  ];

  final _controller = PaperletController(color: const Color(0xFFFFC400));
  final _seen = Set<PaperletAnnotation>.identity();
  double _width = 2;
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_applyThickness);
  }

  @override
  void dispose() {
    _controller.removeListener(_applyThickness);
    _controller.dispose();
    super.dispose();
  }

  // Gives each new drawing the chosen pen thickness.
  void _applyThickness() {
    for (final item in _controller.pending.toList()) {
      if (!_seen.add(item)) continue;
      if (item is! InkAnnotation || item.width == _width) continue;
      if (_controller.tool != PaperletTool.ink) continue;

      final thicker = InkAnnotation(
        pageNumber: item.pageNumber,
        color: item.color,
        strokes: item.strokes,
        width: _width,
      );
      _seen.add(thicker);
      Future.microtask(() {
        if (mounted) _controller.replace(item, thicker);
      });
    }
  }

  Future<void> _save() async {
    if (!_controller.hasUnsavedChanges) return;

    final path = await AnnotationStore.newPath(widget.originalPath);
    await _controller.saveTo(path);
    await AnnotationStore.prune(widget.originalPath, keep: path);
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // Saves automatically when leaving the screen.
  Future<void> _leave() async {
    try {
      if (!_saveFailed) await _save();
    } catch (error) {
      debugPrint('DOCVIEWER: Annotation save error: $error');
      _saveFailed = true;
      if (mounted) {
        _message('Could not save. Go back again to leave without saving.');
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _saveCopy() async {
    try {
      await _save();
      final latest = await AnnotationStore.latest(widget.originalPath);
      final base = widget.fileName.replaceFirst(
        RegExp(r'\.pdf$', caseSensitive: false),
        '',
      );
      final saved = await _channel.invokeMapMethod<String, dynamic>(
        'saveCopy',
        {
          'path': latest ?? widget.currentPath,
          'newName': '${base}_annotated.pdf',
        },
      );
      if (saved != null && mounted) _message('Saved ${saved['fileName']}');
    } catch (error) {
      debugPrint('DOCVIEWER: Annotation copy error: $error');
      if (mounted) _message('Unable to save a copy.');
    }
  }

  Future<void> _removeAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove all annotations?'),
        content: const Text('The PDF will go back to how it was.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await AnnotationStore.prune(widget.originalPath);
    if (mounted) Navigator.of(context).pop();
  }

  Widget _toolbar() {
    final colors = Theme.of(context).colorScheme;

    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    for (final color in _colors)
                      GestureDetector(
                        onTap: () => setState(() => _controller.color = color),
                        child: Container(
                          width: 30,
                          height: 30,
                          margin: const EdgeInsets.only(right: 10),
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              width: 3,
                              color: _controller.color == color
                                  ? colors.primary
                                  : colors.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                    if (_controller.tool == PaperletTool.ink)
                      for (final (width, label) in const [
                        (2.0, 'Thin'),
                        (4.0, 'Medium'),
                        (8.0, 'Thick'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(label),
                            selected: _width == width,
                            onSelected: (_) => setState(() => _width = width),
                          ),
                        ),
                    if (_controller.selected != null)
                      TextButton.icon(
                        onPressed: () =>
                            _controller.remove([_controller.selected!]),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Delete'),
                      ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    for (final (tool, icon, label) in _tools)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => _controller.tool = tool),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            children: [
                              Icon(
                                icon,
                                color: _controller.tool == tool
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                              Text(label, style: const TextStyle(fontSize: 11)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Annotate'),
          actions: [
            ListenableBuilder(
              listenable: _controller,
              builder: (context, _) => Row(
                children: [
                  IconButton(
                    tooltip: 'Undo',
                    onPressed: _controller.canUndo ? _controller.undo : null,
                    icon: const Icon(Icons.undo_rounded),
                  ),
                  IconButton(
                    tooltip: 'Redo',
                    onPressed: _controller.canRedo ? _controller.redo : null,
                    icon: const Icon(Icons.redo_rounded),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (value) =>
                  value == 'copy' ? _saveCopy() : _removeAll(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'copy', child: Text('Save a copy')),
                PopupMenuItem(value: 'clear', child: Text('Remove all')),
              ],
            ),
          ],
        ),
        body: PaperletViewer.file(widget.currentPath, controller: _controller),
        bottomNavigationBar: _toolbar(),
      ),
    );
  }
}
