import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

// Parses CSV text, including quoted fields. Detects , ; or tab.
List<List<String>> parseCsv(String text) {
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  final firstLine = text.split('\n').first;
  var delimiter = ',';
  for (final other in [';', '\t']) {
    if (other.allMatches(firstLine).length >
        delimiter.allMatches(firstLine).length) {
      delimiter = other;
    }
  }

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (row.any((cell) => cell.isNotEmpty)) rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];

    if (quoted) {
      if (char != '"') {
        field.write(char);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (char == '"' && field.isEmpty) {
      quoted = true;
    } else if (char == delimiter) {
      endField();
    } else if (char == '\n') {
      endRow();
    } else if (char != '\r') {
      field.write(char);
    }
  }
  endRow();

  return rows;
}

// Shows a CSV file as a table. The first row is the header.
class CsvView extends StatefulWidget {
  const CsvView({
    super.key,
    this.filePath = '',
    this.rows,
    this.query = '',
  });

  // Rows already read from an Excel sheet.
  final List<List<String>>? rows;

  final String filePath;
  final String query;

  @override
  State<CsvView> createState() => _CsvViewState();
}

class _CsvViewState extends State<CsvView> {
  late final Future<List<List<String>>> _rows = _load();

  Future<List<List<String>>> _load() async {
    if (widget.rows != null) return widget.rows!;
    final bytes = await File(widget.filePath).readAsBytes();
    return compute(parseCsv, utf8.decode(bytes, allowMalformed: true));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return FutureBuilder<List<List<String>>>(
      future: _rows,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Unable to read this CSV file.'));
        }

        final rows = snapshot.data;
        if (rows == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (rows.isEmpty) {
          return const Center(child: Text('This file is empty.'));
        }

        final columns = rows.map((row) => row.length).reduce(max);

        // Column widths are estimated from the first 100 rows.
        final widths = List<double>.generate(columns, (column) {
          var longest = 0;
          for (final row in rows.take(100)) {
            if (column < row.length) longest = max(longest, row[column].length);
          }
          return (longest * 8.0 + 24).clamp(80.0, 240.0);
        });

        final query = widget.query.toLowerCase();
        final data = rows
            .skip(1)
            .where((row) =>
        query.isEmpty ||
            row.any((cell) => cell.toLowerCase().contains(query)))
            .toList();

        Widget buildRow(List<String> row, {bool header = false, Color? color}) {
          return Container(
            color: color,
            child: Row(
              children: [
                for (var i = 0; i < columns; i++)
                  Container(
                    width: widths[i],
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      i < row.length ? row[i] : '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: header ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: widths.reduce((a, b) => a + b),
            child: Column(
              children: [
                buildRow(
                  rows.first,
                  header: true,
                  color: colors.primaryContainer,
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: data.length,
                    itemBuilder: (context, index) => buildRow(
                      data[index],
                      color: index.isOdd
                          ? colors.surfaceContainerHighest
                          : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}