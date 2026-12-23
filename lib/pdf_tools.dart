
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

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