import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores persistent private copies of recently opened documents.
class RecentFile {
  const RecentFile({
    required this.id,
    required this.fileName,
    required this.path,
    required this.documentUri,
    required this.lastOpened,
    required this.sourceKey,
  });

  final String id;
  final String fileName;
  final String path;
  final String? documentUri;
  final int lastOpened;
  final String sourceKey;

  Map<String, dynamic> toJson() => {
    'id': id,
    'fileName': fileName,
    'path': path,
    'documentUri': documentUri,
    'lastOpened': lastOpened,
    'sourceKey': sourceKey,
  };

  factory RecentFile.fromJson(Map<String, dynamic> json) {
    return RecentFile(
      id: json['id'] as String,
      fileName: json['fileName'] as String,
      path: json['path'] as String,
      documentUri: json['documentUri'] as String?,
      lastOpened: json['lastOpened'] as int? ?? 0,
      sourceKey: json['sourceKey'] as String? ?? '',
    );
  }

  RecentFile copyWith({
    String? fileName,
    String? path,
    String? documentUri,
    int? lastOpened,
    String? sourceKey,
  }) {
    return RecentFile(
      id: id,
      fileName: fileName ?? this.fileName,
      path: path ?? this.path,
      documentUri: documentUri ?? this.documentUri,
      lastOpened: lastOpened ?? this.lastOpened,
      sourceKey: sourceKey ?? this.sourceKey,
    );
  }
}

class RecentFiles {
  RecentFiles._();

  static const String _storageKey = 'docviewer_recent_files_v1';
  static const int maxFiles = 20;

  static Future<Directory> _directory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/recent_documents');

    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }

    return directory;
  }

  static Future<List<RecentFile>> getAll() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString(_storageKey);

    if (saved == null || saved.isEmpty) return [];

    try {
      final decoded = jsonDecode(saved) as List<dynamic>;
      final files = <RecentFile>[];

      for (final item in decoded) {
        if (item is! Map) continue;

        try {
          final recent = RecentFile.fromJson(Map<String, dynamic>.from(item));

          if (await File(recent.path).exists()) {
            files.add(recent);
          }
        } catch (_) {
          // Ignore invalid entries without affecting other recent files.
        }
      }

      files.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));

      if (files.length != decoded.length) {
        await _save(files);
      }

      return files;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<RecentFile> files) async {
    final preferences = await SharedPreferences.getInstance();

    await preferences.setString(
      _storageKey,
      jsonEncode(files.map((file) => file.toJson()).toList()),
    );
  }

  /// Creates a persistent copy and adds or updates the recent-file entry.
  static Future<RecentFile> addOrUpdate({
    required String sourcePath,
    required String fileName,
    String? documentUri,
  }) async {
    final source = File(sourcePath);

    if (!await source.exists()) {
      throw Exception('The selected document could not be found.');
    }

    final directory = await _directory();
    final existingFiles = await getAll();

    final sourceKey = documentUri != null && documentUri.isNotEmpty
        ? 'uri:$documentUri'
        : 'file:${fileName.toLowerCase()}:${await source.length()}';

    final existingIndex = existingFiles.indexWhere(
      (file) => file.sourceKey == sourceKey,
    );

    final id = existingIndex >= 0
        ? existingFiles[existingIndex].id
        : DateTime.now().microsecondsSinceEpoch.toString();

    final extension = _extensionFor(fileName, sourcePath);
    final destination = File('${directory.path}/$id$extension');

    // Do not copy a file onto itself.
    if (source.absolute.path != destination.absolute.path) {
      final temporary = File('${destination.path}.tmp');

      try {
        await source.copy(temporary.path);

        if (await destination.exists()) {
          await destination.delete();
        }

        await temporary.rename(destination.path);
      } catch (_) {
        if (await temporary.exists()) {
          await temporary.delete();
        }
        rethrow;
      }
    }

    final recent = RecentFile(
      id: id,
      fileName: fileName,
      path: destination.path,
      documentUri: documentUri,
      lastOpened: DateTime.now().millisecondsSinceEpoch,
      sourceKey: sourceKey,
    );

    final updated = [...existingFiles];

    if (existingIndex >= 0) {
      updated.removeAt(existingIndex);
    }

    updated.insert(0, recent);

    // Keep only the newest 20 entries.
    final removed = updated.length > maxFiles
        ? updated.sublist(maxFiles)
        : <RecentFile>[];

    final kept = updated.take(maxFiles).toList();

    await _save(kept);

    for (final oldFile in removed) {
      await _deletePrivateCopy(oldFile);
    }

    return recent;
  }

  static String _extensionFor(String fileName, String sourcePath) {
    final nameExtension = _validExtension(fileName);
    if (nameExtension != null) return nameExtension;

    return _validExtension(sourcePath) ?? '.bin';
  }

  static String? _validExtension(String value) {
    final name = value.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');

    if (dot <= 0 || dot == name.length - 1) return null;

    final extension = name.substring(dot).toLowerCase();

    if (!RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(extension)) {
      return null;
    }

    return extension;
  }

  static Future<void> updateDetails({
    required String id,
    required String fileName,
    String? documentUri,
  }) async {
    final files = await getAll();
    final index = files.indexWhere((file) => file.id == id);

    if (index == -1) return;

    files[index] = files[index].copyWith(
      fileName: fileName,
      documentUri: documentUri,
      lastOpened: DateTime.now().millisecondsSinceEpoch,
    );

    await _save(files);
  }

  static Future<void> touch(String id) async {
    final files = await getAll();
    final index = files.indexWhere((file) => file.id == id);

    if (index == -1) return;

    final file = files.removeAt(index);
    files.insert(
      0,
      file.copyWith(lastOpened: DateTime.now().millisecondsSinceEpoch),
    );

    await _save(files);
  }

  /// Removes the recent entry and its private copy, not the original file.
  static Future<void> remove(String id) async {
    final files = await getAll();
    final index = files.indexWhere((file) => file.id == id);

    if (index == -1) return;

    final removed = files.removeAt(index);
    await _save(files);
    await _deletePrivateCopy(removed);
  }

  /// Clears Recent Files and its private copies only.
  static Future<void> clearAll() async {
    final files = await getAll();
    await _save([]);

    for (final file in files) {
      await _deletePrivateCopy(file);
    }
  }

  static Future<void> _deletePrivateCopy(RecentFile recent) async {
    try {
      final directory = await _directory();
      final file = File(recent.path);

      // Only delete files inside DocViewer's recent_documents folder.
      final expectedPrefix =
          '${directory.absolute.path}${Platform.pathSeparator}';

      if (file.absolute.path.startsWith(expectedPrefix) &&
          await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // A failed cleanup must not interrupt the rest of the app.
    }
  }
}
