import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

// Splits text into short pieces, so pause and resume repeat very little.
List<String> splitForSpeech(String text, {int limit = 500}) {
  final pieces = <String>[];

  for (var part in text.split(RegExp(r'(?<=[.!?।])\s+|\n{2,}'))) {
    part = part.replaceAll(RegExp(r'\s+'), ' ').trim();

    while (part.length > limit) {
      var cut = part.lastIndexOf(' ', limit);
      if (cut <= 0) cut = limit;
      pieces.add(part.substring(0, cut));
      part = part.substring(cut).trim();
    }
    if (part.isNotEmpty) pieces.add(part);
  }

  return pieces;
}

// Player bar shown at the bottom of the viewer.
class ReadAloudBar extends StatefulWidget {
  const ReadAloudBar({
    super.key,
    required this.loadText,
    required this.onClose,
    this.onWord,
    this.showText = true,
  });

  // Position of the spoken word, counted in non-space characters.
  final void Function(int before, int length)? onWord;
  final bool showText;

  final Future<String> Function() loadText;
  final VoidCallback onClose;

  @override
  State<ReadAloudBar> createState() => _ReadAloudBarState();
}

class _ReadAloudBarState extends State<ReadAloudBar> {
  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  final _tts = FlutterTts();
  List<String> _pieces = [];
  List<int> _starts = []; // Where each piece begins in the whole text.
  int _total = 0;

  int _index = 0; // Current piece.
  int _wordStart = 0; // Highlighted word inside the current piece.
  int _wordEnd = 0;

  int _run = 0; // Changes whenever playback is paused or restarted.
  int _speed = 1;
  bool _playing = false;
  bool _resumeAfterDrag = false;
  String _spoken = '';
  int _spokenOffset = 0;
  String _message = 'Preparing...';

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final text = await widget.loadText();
      if (!mounted) return;

      final pieces = splitForSpeech(text);
      if (pieces.isEmpty) {
        setState(() => _message = 'No readable text found');
        return;
      }

      for (final piece in pieces) {
        _starts.add(_total);
        _total += piece.length;
      }
      _pieces = pieces;

      // Android reports each word as it is spoken.
      _tts.setProgressHandler((spoken, start, end, word) {
        if (!mounted || !_playing || spoken != _spoken) return;
        setState(() {
          _wordStart = _spokenOffset + start;
          _wordEnd = _spokenOffset + end;
        });
        _reportWord();
      });

      await _tts.awaitSpeakCompletion(true);
      if (mounted) await _play();
    } catch (error) {
      debugPrint('DOCVIEWER: Read aloud error: $error');
      if (mounted) setState(() => _message = 'Unable to read aloud');
    }
  }

  int _letters(String text) => text.replaceAll(RegExp(r'\s+'), '').length;

  void _reportWord() {
    if (widget.onWord == null || _index >= _pieces.length) return;

    var before = 0;
    for (var i = 0; i < _index; i++) {
      before += _letters(_pieces[i]);
    }
    final piece = _pieces[_index];

    widget.onWord!(
      before + _letters(piece.substring(0, _wordStart)),
      _letters(piece.substring(_wordStart, _wordEnd)),
    );
  }

  // Speaks from the highlighted word to the end.
  Future<void> _play() async {
    final run = ++_run;

    // Play again from the start after finishing.
    if (_index >= _pieces.length) _moveTo(0);
    setState(() => _playing = true);

    while (mounted && run == _run && _index < _pieces.length) {
      final piece = _pieces[_index];
      final isHindi = RegExp(r'[\u0900-\u097F]').hasMatch(piece);

      await _tts.setLanguage(isHindi ? 'hi-IN' : 'en-IN');
      await _tts.setSpeechRate(0.5 * _speeds[_speed]);
      if (!mounted || run != _run) return;

      _spokenOffset = _wordStart;
      _spoken = piece.substring(_spokenOffset);
      await _tts.speak(_spoken);
      if (!mounted || run != _run) return;

      setState(() {
        _index++;
        _wordStart = 0;
        _wordEnd = 0;
      });
    }

    if (mounted && run == _run) setState(() => _playing = false);
  }

  Future<void> _pause() async {
    _run++;
    setState(() => _playing = false);
    await _tts.stop();
  }

  // Jumps to a position counted in characters.
  void _moveTo(int position) {
    var index = _starts.lastIndexWhere((start) => start <= position);
    if (index < 0) index = 0;

    final piece = _pieces[index];
    final inside = (position - _starts[index]).clamp(0, piece.length - 1);

    setState(() {
      _index = index;
      // Start at the beginning of the word.
      _wordStart = piece.lastIndexOf(' ', inside) + 1;
      final space = piece.indexOf(' ', _wordStart);
      _wordEnd = space < 0 ? piece.length : space;
    });
    _reportWord();
  }

  // Restarts from a new position or speed, if it was playing.
  Future<void> _change(VoidCallback update) async {
    final wasPlaying = _playing;
    await _pause();
    if (!mounted) return;
    update();
    if (wasPlaying) await _play();
  }

  @override
  void dispose() {
    _run++;
    _tts.stop();
    super.dispose();
  }

  Widget _highlightedText(ColorScheme colors) {
    if (_pieces.isEmpty) return Text(_message);
    if (_index >= _pieces.length) return const Text('Finished');

    final piece = _pieces[_index];
    final start = _wordStart.clamp(0, piece.length);
    final end = _wordEnd.clamp(start, piece.length);

    // Skip earlier lines so the current word stays visible.
    final from = start > 80 ? piece.lastIndexOf(' ', start - 50) + 1 : 0;

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: piece.substring(from, start)),
          TextSpan(
            text: piece.substring(start, end),
            style: TextStyle(
              backgroundColor: colors.primary,
              color: colors.onPrimary,
            ),
          ),
          TextSpan(text: piece.substring(end)),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, height: 1.5),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _pieces.isNotEmpty;
    final position = !ready
        ? 0
        : _index >= _pieces.length
        ? _total
        : _starts[_index] + _wordStart;

    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // PDFs are highlighted on the page instead.
              if (widget.showText || !ready)
                _highlightedText(Theme.of(context).colorScheme),
              Slider(
                max: ready ? _total.toDouble() : 1,
                value: position.toDouble().clamp(
                  0,
                  ready ? _total.toDouble() : 1,
                ),
                onChangeStart: !ready
                    ? null
                    : (_) {
                        _resumeAfterDrag = _playing;
                        _pause();
                      },
                onChanged: ready ? (value) => _moveTo(value.round()) : null,
                onChangeEnd: !ready
                    ? null
                    : (_) {
                        if (_resumeAfterDrag) _play();
                      },
              ),
              Row(
                children: [
                  Text(ready ? '${(position * 100 / _total).round()}%' : ''),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Previous sentence',
                    onPressed: ready && _index > 0
                        ? () => _change(() => _moveTo(_starts[_index - 1]))
                        : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  IconButton.filled(
                    tooltip: _playing ? 'Pause' : 'Play',
                    onPressed: !ready ? null : (_playing ? _pause : _play),
                    icon: Icon(
                      _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next sentence',
                    onPressed: ready && _index < _pieces.length - 1
                        ? () => _change(() => _moveTo(_starts[_index + 1]))
                        : null,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: ready
                        ? () => _change(
                            () => setState(
                              () => _speed = (_speed + 1) % _speeds.length,
                            ),
                          )
                        : null,
                    child: Text('${_speeds[_speed]}x'),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
