import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'csv_view.dart';

// Read-only preview of Word and Excel files.
class OfficeView extends StatefulWidget {
  const OfficeView({super.key, required this.filePath, this.query = ''});

  final String filePath;
  final String query;

  @override
  State<OfficeView> createState() => _OfficeViewState();
}

class _OfficeViewState extends State<OfficeView> {
  static const MethodChannel _channel =
  MethodChannel('com.docviewer.docviewer/document');

  late final Future<Map<String, dynamic>?> _content =
  _channel.invokeMapMethod<String, dynamic>(
    'readOffice',
    {'path': widget.filePath},
  );

  int _sheet = 0;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _content,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Unable to read this file.'));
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
              child: CsvView(
                key: ValueKey(_sheet),
                rows: rows,
                query: widget.query,
              ),
            ),
          ],
        );
      },
    );
  }
}