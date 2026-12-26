import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'sheet_grid.dart';

// Read-only preview of Word and Excel files.
class OfficeView extends StatefulWidget {
  const OfficeView({
    super.key,
    required this.filePath,
    this.query = '',
    this.onContent,
    this.decimals,
  });

  // Decimal places shown in Excel sheets. null shows the original.
  final int? decimals;

  // Gives the loaded text to Read aloud.
  final ValueChanged<Map<String, dynamic>>? onContent;

  final String filePath;
  final String query;

  @override
  State<OfficeView> createState() => _OfficeViewState();
}

class _OfficeViewState extends State<OfficeView> {
  static const MethodChannel _channel =
  MethodChannel('com.docviewer.docviewer/document');

  late Future<Map<String, dynamic>?> _content;

  @override
  void initState() {
    super.initState();
    _content = _load();
  }

  // Asks for the password until it is right or the user cancels.
  Future<Map<String, dynamic>?> _load() async {
    String? password;

    while (true) {
      try {
        final content = await _channel.invokeMapMethod<String, dynamic>(
          'readOffice',
          {'path': widget.filePath, 'password': password},
        );
        if (content != null && mounted) widget.onContent?.call(content);
        return content;
      } on PlatformException catch (error) {
        final locked = error.code == 'password_required' ||
            error.code == 'wrong_password';
        if (!locked || !mounted) rethrow;

        password = await askPassword(
          context,
          wrong: error.code == 'wrong_password',
        );
        if (password == null) rethrow;
      }
    }
  }

  int _sheet = 0;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _content,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          final error = snapshot.error;
          final code = error is PlatformException ? error.code : '';

          if (code == 'password_required' || code == 'wrong_password') {
            return Center(
              child: FilledButton(
                onPressed: () => setState(() {
                  _content = _load();
                }),
                child: const Text('Enter password'),
              ),
            );
          }

          final message = error is PlatformException ? error.message : null;
          return Center(child: Text(message ?? 'Unable to read this file.'));
        }

        final content = snapshot.data;
        if (content == null) {
          return const Center(child: CircularProgressIndicator());
        }

        final query = widget.query.toLowerCase();

        // Word files.
        if (content['paragraphs'] != null) {
          final paragraphs = List<String>.from(content['paragraphs'] as List)
              .where((p) => p.toLowerCase().contains(query))
              .toList();

          return SelectionArea(
            child: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: paragraphs.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  paragraphs[index],
                  style: const TextStyle(fontSize: 15, height: 1.5),
                ),
              ),
            ),
          );
        }

        // Excel files.
        final sheets = content['sheets'] as List;
        if (sheets.isEmpty) {
          return const Center(child: Text('This file is empty.'));
        }

        final rows = (sheets[_sheet]['rows'] as List)
            .map((row) => List<String>.from(row as List))
            .toList();

        return Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (var i = 0; i < sheets.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(sheets[i]['name'] as String),
                        selected: i == _sheet,
                        onSelected: (_) => setState(() => _sheet = i),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: SheetGrid(
                key: ValueKey(_sheet),
                rows: rows,
                merges: [
                  for (final m in (sheets[_sheet]['merges'] as List))
                    CellRange(
                      m[0] as int,
                      m[1] as int,
                      m[2] as int,
                      m[3] as int,
                    ),
                ],
                widths: [
                  for (final w in (sheets[_sheet]['widths'] as List))
                    (w as num).toDouble(),
                ],
                query: widget.query,
                decimals: widget.decimals,
              ),
            ),
          ],
        );
      },
    );
  }
}

// Returns null if the user cancels.
Future<String?> askPassword(BuildContext context, {bool wrong = false}) {
  var input = '';

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Password required'),
      content: TextField(
        autofocus: true,
        obscureText: true,
        decoration: InputDecoration(
          hintText: 'Password',
          errorText: wrong ? 'Wrong password. Try again.' : null,
        ),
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
          child: const Text('Open'),
        ),
      ],
    ),
  );
}