import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

const _rowHeight = 40.0;
const _headerHeight = 32.0;
const _numberWidth = 48.0;

// 0 -> A, 25 -> Z, 26 -> AA
String columnName(int index) {
  var name = '';
  for (var n = index + 1; n > 0; n = (n - 1) ~/ 26) {
    name = String.fromCharCode(65 + (n - 1) % 26) + name;
  }
  return name;
}

// Shortens long decimals for display. null keeps the original value.
String roundValue(String value, int? places) {
  if (places == null) return value;

  final match = RegExp(r'^-?\d+(\.\d+)?([eE]-?\d+)?$').firstMatch(value);
  if (match == null) return value;

  final decimals = (match.group(1)?.length ?? 1) - 1;
  if (match.group(2) == null && decimals <= places) return value;

  var text = double.parse(value).toStringAsFixed(places);
  if (text.contains('.')) {
    // Drop extra zeros: 37.5000 becomes 37.5.
    text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  return text == '-0' ? '0' : text;
}

// A rectangle of cells. Rows and columns count from 0.
class CellRange {
  const CellRange(this.top, this.left, this.bottom, this.right);

  final int top, left, bottom, right;

  bool overlaps(CellRange o) =>
      top <= o.bottom && bottom >= o.top && left <= o.right && right >= o.left;
}

// Read-only spreadsheet with cell, row, column and block selection.
class SheetGrid extends StatefulWidget {
  const SheetGrid({
    super.key,
    required this.rows,
    this.merges = const [],
    this.widths = const [],
    this.query = '',
    this.decimals,
  });

  final List<List<String>> rows;
  final List<CellRange> merges;
  final List<double> widths; // 0 means "work it out".
  final String query;
  final int? decimals;

  @override
  State<SheetGrid> createState() => _SheetGridState();
}

class _SheetGridState extends State<SheetGrid> with TickerProviderStateMixin {
  late final _x = AnimationController.unbounded(vsync: this);
  late final _y = AnimationController.unbounded(vsync: this);

  late final int _rowCount;
  late final int _columnCount;
  final List<double> _starts = [0]; // Left edge of each column.
  final Map<(int, int), CellRange> _merged = {};

  Size _size = Size.zero;
  CellRange? _selection;
  (int, int) _anchor = (0, 0);
  String _label = 'Tap a cell, row number or column letter';

  @override
  void initState() {
    super.initState();
    var rows = widget.rows.length;
    var columns = widget.rows.fold(0, (n, row) => max(n, row.length));
    for (final m in widget.merges) {
      rows = max(rows, min(m.bottom + 1, 65536));
      columns = max(columns, min(m.right + 1, 500));
    }
    _rowCount = max(rows, 1);
    _columnCount = max(columns, 1);

    for (var c = 0; c < _columnCount; c++) {
      var width = c < widget.widths.length ? widget.widths[c] : 0.0;
      if (width <= 0) {
        var longest = 0;
        for (final row in widget.rows.take(100)) {
          if (c < row.length) longest = max(longest, row[c].length);
        }
        width = (longest * 7.5 + 20).clamp(72.0, 220.0);
      }
      _starts.add(_starts.last + width);
    }

    for (final m in widget.merges) {
      for (var r = m.top; r <= min(m.bottom, _rowCount - 1); r++) {
        for (var c = m.left; c <= min(m.right, _columnCount - 1); c++) {
          _merged[(r, c)] = m;
        }
      }
    }
  }

  @override
  void didUpdateWidget(SheetGrid old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query && widget.query.isNotEmpty) _findFirst();
  }

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  String _value(int r, int c) =>
      r < widget.rows.length && c < widget.rows[r].length
          ? widget.rows[r][c]
          : '';

  double get _maxX =>
      max(0.0, _starts.last - (_size.width - _numberWidth));
  double get _maxY =>
      max(0.0, _rowCount * _rowHeight - (_size.height - _headerHeight));

  int _columnAt(double x) {
    var low = 0, high = _columnCount - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_starts[mid + 1] <= x) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  void _scrollTo(int r, int c) {
    _x.stop();
    _y.stop();
    _x.value = (_starts[c] - 20).clamp(0.0, _maxX);
    _y.value = (r * _rowHeight - _rowHeight * 2).clamp(0.0, _maxY);
  }

  void _findFirst() {
    final query = widget.query.toLowerCase();
    for (var r = 0; r < widget.rows.length; r++) {
      for (var c = 0; c < widget.rows[r].length; c++) {
        if (widget.rows[r][c].toLowerCase().contains(query)) {
          return _scrollTo(r, c);
        }
      }
    }
  }

  void _select(CellRange range, String label) =>
      setState(() {
        _selection = range;
        _label = label;
      });

  void _tap(Offset p, {bool extend = false}) {
    final onNumbers = p.dx < _numberWidth;
    final onLetters = p.dy < _headerHeight;
    if (onNumbers && onLetters) return;

    final x = p.dx - _numberWidth + _x.value.clamp(0.0, _maxX);
    final y = p.dy - _headerHeight + _y.value.clamp(0.0, _maxY);
    if (!onNumbers && x >= _starts.last) return;
    if (!onLetters && y >= _rowCount * _rowHeight) return;

    final c = onNumbers ? 0 : _columnAt(x);
    final r = onLetters ? 0 : (y / _rowHeight).floor();
    final (ar, ac) = extend ? _anchor : (r, c);
    _anchor = (ar, ac);

    final top = min(ar, r), bottom = max(ar, r);
    final left = min(ac, c), right = max(ac, c);

    if (onNumbers) {
      _select(
        CellRange(top, 0, bottom, _columnCount - 1),
        top == bottom ? 'Row ${top + 1}' : 'Rows ${top + 1}-${bottom + 1}',
      );
    } else if (onLetters) {
      _select(
        CellRange(0, left, _rowCount - 1, right),
        left == right
            ? 'Column ${columnName(left)} (${left + 1})'
            : 'Columns ${columnName(left)}-${columnName(right)}',
      );
    } else if (extend) {
      _select(
        CellRange(top, left, bottom, right),
        '${columnName(left)}${top + 1}:${columnName(right)}${bottom + 1}',
      );
    } else {
      final m = _merged[(r, c)] ?? CellRange(r, c, r, c);
      _select(
        m,
        '${columnName(m.left)}${m.top + 1}: ${_value(m.top, m.left)}',
      );
    }
  }

  Future<void> _goTo() async {
    var input = '';
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Go to'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(hintText: 'A7, 7, BC or col 55'),
          onChanged: (value) => input = value,
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, input),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (text == null || !mounted) return;

    final match = RegExp(r'^(?:COL\s*(\d+)|([A-Z]*)(\d*))$')
        .firstMatch(text.trim().toUpperCase());
    final letters = match?.group(2) ?? '';
    final digits = match?.group(3) ?? '';

    int? column = int.tryParse(match?.group(1) ?? '');
    if (letters.isNotEmpty && letters.length < 4) {
      column = letters.codeUnits.fold<int>(0, (n, u) => n * 26 + u - 64);
    }
    final row = int.tryParse(digits);

    final valid = (row != null || column != null) &&
        (row == null || (row >= 1 && row <= _rowCount)) &&
        (column == null || (column >= 1 && column <= _columnCount));

    if (!valid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That is not in this sheet.')),
      );
      return;
    }

    final r = (row ?? 1) - 1, c = (column ?? 1) - 1;
    _anchor = (r, c);

    if (column == null) {
      _select(CellRange(r, 0, r, _columnCount - 1), 'Row $row');
    } else if (row == null) {
      _select(
        CellRange(0, c, _rowCount - 1, c),
        'Column ${columnName(c)} ($column)',
      );
    } else {
      _select(CellRange(r, c, r, c), '${columnName(c)}$row: ${_value(r, c)}');
    }
    _scrollTo(r, c);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                onPressed: _goTo,
                icon: const Icon(Icons.my_location_rounded, size: 18),
                label: const Text('Go to'),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              _size = box.biggest;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _tap(d.localPosition),
                onLongPressStart: (d) => _tap(d.localPosition, extend: true),
                onPanDown: (_) {
                  _x.stop();
                  _y.stop();
                },
                onPanUpdate: (d) {
                  _x.value = (_x.value - d.delta.dx).clamp(0.0, _maxX);
                  _y.value = (_y.value - d.delta.dy).clamp(0.0, _maxY);
                },
                // Keep gliding after a swipe.
                onPanEnd: (d) {
                  final v = d.velocity.pixelsPerSecond;
                  _x.animateWith(FrictionSimulation(0.135, _x.value, -v.dx));
                  _y.animateWith(FrictionSimulation(0.135, _y.value, -v.dy));
                },
                child: ClipRect(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _GridPainter(this, Theme.of(context).colorScheme),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// Draws only the cells that are on screen, so large sheets stay fast.
class _GridPainter extends CustomPainter {
  _GridPainter(this.grid, this.colors)
      : super(repaint: Listenable.merge([grid._x, grid._y]));

  final _SheetGridState grid;
  final ColorScheme colors;

  void _box(
      Canvas canvas,
      Rect rect,
      String text,
      Color fill, {
        bool center = false,
        bool bold = false,
      }) {
    canvas.drawRect(rect, Paint()..color = fill);
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = colors.outlineVariant,
    );
    if (text.isEmpty || rect.width < 12) return;

    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 12,
          color: colors.onSurface,
          fontWeight: bold ? FontWeight.w700 : null,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: center ? TextAlign.center : TextAlign.left,
      maxLines: max(1, (rect.height / 17).floor()),
      ellipsis: '…',
    )..layout(minWidth: rect.width - 8, maxWidth: rect.width - 8);

    painter.paint(
      canvas,
      Offset(rect.left + 4, rect.center.dy - painter.height / 2),
    );
    painter.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dx = grid._x.value.clamp(0.0, grid._maxX);
    final dy = grid._y.value.clamp(0.0, grid._maxY);
    final starts = grid._starts;
    final query = grid.widget.query.toLowerCase();
    final selection = grid._selection;

    final firstRow = (dy / _rowHeight).floor();
    final lastRow = min(
      grid._rowCount - 1,
      ((dy + size.height) / _rowHeight).floor(),
    );
    final firstColumn = grid._columnAt(dx);
    final lastColumn = grid._columnAt(dx + size.width);

    Rect area(CellRange m) => Rect.fromLTRB(
      _numberWidth + starts[m.left] - dx,
      _headerHeight + m.top * _rowHeight - dy,
      _numberWidth + starts[min(m.right + 1, grid._columnCount)] - dx,
      _headerHeight + (m.bottom + 1) * _rowHeight - dy,
    );

    canvas.drawRect(Offset.zero & size, Paint()..color = colors.surface);
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(_numberWidth, _headerHeight, size.width, size.height),
    );

    final drawn = <CellRange>{};
    for (var r = firstRow; r <= lastRow; r++) {
      for (var c = firstColumn; c <= lastColumn; c++) {
        final merge = grid._merged[(r, c)];
        if (merge != null && !drawn.add(merge)) continue;

        final cell = merge ?? CellRange(r, c, r, c);
        final value = grid._value(cell.top, cell.left);
        final found =
            query.isNotEmpty && value.toLowerCase().contains(query);
        final selected = selection != null && selection.overlaps(cell);

        _box(
          canvas,
          area(cell),
          roundValue(value, grid.widget.decimals),
          found
              ? const Color(0x66FFC400)
              : selected
              ? colors.primaryContainer
              : colors.surface,
          center: merge != null || double.tryParse(value) != null,
        );
      }
    }

    if (selection != null) {
      canvas.drawRect(
        area(selection),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = colors.primary,
      );
    }
    canvas.restore();

    // Column letters and row numbers stay in place.
    final header = colors.surfaceContainerHighest;
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(_numberWidth, 0, size.width, _headerHeight),
    );
    for (var c = firstColumn; c <= lastColumn; c++) {
      final active = selection != null &&
          c >= selection.left &&
          c <= selection.right;
      _box(
        canvas,
        Rect.fromLTRB(
          _numberWidth + starts[c] - dx,
          0,
          _numberWidth + starts[c + 1] - dx,
          _headerHeight,
        ),
        columnName(c),
        active ? colors.primaryContainer : header,
        center: true,
        bold: true,
      );
    }
    canvas.restore();

    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(0, _headerHeight, _numberWidth, size.height),
    );
    for (var r = firstRow; r <= lastRow; r++) {
      final active = selection != null &&
          r >= selection.top &&
          r <= selection.bottom;
      _box(
        canvas,
        Rect.fromLTWH(
          0,
          _headerHeight + r * _rowHeight - dy,
          _numberWidth,
          _rowHeight,
        ),
        '${r + 1}',
        active ? colors.primaryContainer : header,
        center: true,
      );
    }
    canvas.restore();
    _box(
      canvas,
      const Rect.fromLTWH(0, 0, _numberWidth, _headerHeight),
      '',
      header,
    );
  }

  @override
  bool shouldRepaint(_GridPainter old) => true;
}