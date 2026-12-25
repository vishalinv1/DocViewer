import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

// Deleted files are kept inside the app's private storage.
// Each one sits in a folder named after the time it was deleted.
class RecycleBin {
  static Future<Directory> _folder() async {
    final root = await getApplicationSupportDirectory();
    return Directory('${root.path}/recycle_bin').create(recursive: true);
  }

  static Future<File> add(String path, String name) async {
    final root = await _folder();
    final item = await Directory(
      '${root.path}/${DateTime.now().millisecondsSinceEpoch}',
    ).create();
    return File(path).copy('${item.path}/${name.replaceAll('/', '_')}');
  }

  static Future<void> remove(File file) => file.parent.delete(recursive: true);

  // Newest first.
  static Future<List<File>> items() async {
    final root = await _folder();
    final files = <File>[];

    await for (final item in root.list()) {
      if (item is Directory) {
        files.addAll(
          await item.list().where((e) => e is File).cast<File>().toList(),
        );
      }
    }
    return files..sort((a, b) => b.parent.path.compareTo(a.parent.path));
  }
}

class RecycleBinPage extends StatefulWidget {
  const RecycleBinPage({super.key});

  @override
  State<RecycleBinPage> createState() => _RecycleBinPageState();
}

class _RecycleBinPageState extends State<RecycleBinPage> {
  static const _channel = MethodChannel('com.docviewer.docviewer/document');

  List<File>? _files;

  void _showStorageInfo() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),

        title: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: const Color(0x147C3AED),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.info_outline_rounded,
                color: Color(0xFF7C3AED),
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Important information',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),

        content: const Text(
          'Files in the Recycle Bin are stored on your device.\n\n'
          'If you uninstall DocViewer or clear its app data, '
          'these files will be permanently deleted and cannot be recovered.',
          style: TextStyle(fontSize: 15, height: 1.5),
        ),

        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF6D45D8),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final files = await RecycleBin.items();
    if (mounted) setState(() => _files = files);
  }

  String _name(File file) => file.uri.pathSegments.last;

  String _details(File file) {
    final time = DateTime.fromMillisecondsSinceEpoch(
      int.tryParse(file.parent.path.split('/').last) ?? 0,
    );
    final kb = (file.lengthSync() / 1024).ceil();
    return 'Deleted ${time.day}/${time.month}/${time.year} · $kb KB';
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // Android asks where to save the restored file.
  Future<void> _restore(File file) async {
    try {
      final saved = await _channel.invokeMapMethod<String, dynamic>(
        'saveCopy',
        {'path': file.path, 'newName': _name(file)},
      );
      if (saved == null) return; // Cancelled, so it stays in the bin.

      await RecycleBin.remove(file);
      if (mounted) _message('Restored ${saved['fileName']}');
      await _load();
    } catch (error) {
      debugPrint('DOCVIEWER: Restore error: $error');
      if (mounted) _message('Unable to restore this file.');
    }
  }

  Future<void> _deleteForever(List<File> files, String question) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(question),
        content: const Text('This cannot be undone.'),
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
    if (confirmed != true) return;

    for (final file in files) {
      await RecycleBin.remove(file);
    }
    await _load();
  }

  // Icon and color for each file type.
  (IconData, Color) _style(String name) {
    final type = name.split('.').last.toLowerCase();

    if (type == 'pdf') {
      return (Icons.picture_as_pdf_rounded, const Color(0xFFE5484D));
    }
    if (type.startsWith('doc')) {
      return (Icons.description_rounded, const Color(0xFF2F6FE4));
    }
    if (type.startsWith('xls')) {
      return (Icons.table_chart_rounded, const Color(0xFF1F9D57));
    }
    if (type.startsWith('ppt')) {
      return (Icons.slideshow_rounded, const Color(0xFFE8710A));
    }
    return (Icons.grid_on_rounded, const Color(0xFF0E9AA7));
  }

  // Banner showing how much is in the bin.
  Widget _summary(List<File> files) {
    final bytes = files.fold<int>(0, (sum, file) => sum + file.lengthSync());
    final size = bytes < 1024 * 1024
        ? '${(bytes / 1024).ceil()} KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4338CA), Color(0xFF7C3AED)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 26,
            backgroundColor: Color(0x33FFFFFF),
            child: Icon(Icons.recycling_rounded, color: Colors.white, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  files.length == 1 ? '1 file' : '${files.length} files',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '$size stored on this device',
                  style: const TextStyle(color: Color(0xD9FFFFFF)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileCard(File file) {
    final colors = Theme.of(context).colorScheme;
    final (icon, color) = _style(_name(file));

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: color, size: 27),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _name(file),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _details(file),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => _restore(file),
                    icon: const Icon(Icons.restore_rounded, size: 20),
                    label: const Text('Restore'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        _deleteForever([file], 'Delete permanently?'),
                    icon: const Icon(Icons.delete_forever_rounded, size: 20),
                    label: const Text('Delete'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(
                        color: colors.error.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
    final colors = Theme.of(context).colorScheme;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 48,
            backgroundColor: colors.primaryContainer,
            child: Icon(
              Icons.recycling_rounded,
              size: 48,
              color: colors.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Recycle bin is empty',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Files you delete will appear here.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Recycle bin',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (files != null && files.isNotEmpty)
            TextButton.icon(
              onPressed: () => _deleteForever(files, 'Empty recycle bin?'),
              icon: const Icon(Icons.delete_sweep_rounded),
              label: const Text('Empty'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
            ),

          IconButton(
            onPressed: _showStorageInfo,
            icon: const Icon(Icons.info_outline_rounded),
            tooltip: 'Information',
          ),

          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: files == null
            ? const Center(child: CircularProgressIndicator())
            : files.isEmpty
            ? _emptyState()
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [_summary(files), ...files.map(_fileCard)],
              ),
      ),
    );
  }
}
