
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
  });

  final Future<String> Function() loadText;
  final VoidCallback onClose;

  @override
  State<ReadAloudBar> createState() => _ReadAloudBarState();
}

class _ReadAloudBarState extends State<ReadAloudBar> {
  static const _speeds = [0.75, 1.0, 1.25, 1.5];

  final _tts = FlutterTts();
  List<String> _pieces = [];
  int _index = 0;
  int _run = 0; // Changes whenever playback is paused or restarted.
  int _speed = 1;
  bool _playing = false;
  String _status = 'Preparing...';

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final text = await widget.loadText();
      if (!mounted) return;

      _pieces = splitForSpeech(text);
      if (_pieces.isEmpty) {
        setState(() => _status = 'No readable text found');
        return;
      }

      await _tts.awaitSpeakCompletion(true);
      if (mounted) await _play();
    } catch (error) {
      debugPrint('DOCVIEWER: Read aloud error: $error');
      if (mounted) setState(() => _status = 'Unable to read aloud');
    }
  }

  Future<void> _play() async {
    final run = ++_run;
    setState(() {
      _playing = true;
      _status = 'Reading...';
    });

    while (mounted && run == _run && _index < _pieces.length) {
      final piece = _pieces[_index];
      final isHindi = RegExp(r'[\u0900-\u097F]').hasMatch(piece);

      await _tts.setLanguage(isHindi ? 'hi-IN' : 'en-IN');
      await _tts.setSpeechRate(0.5 * _speeds[_speed]);
      if (!mounted || run != _run) return;

      await _tts.speak(piece);
      if (run == _run) _index++;
    }

    if (mounted && run == _run) widget.onClose();
  }

  Future<void> _pause() async {
    _run++;
    setState(() {
      _playing = false;
      _status = 'Paused';
    });
    await _tts.stop();
  }

  @override
  void dispose() {
    _run++;
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _pieces.isNotEmpty;

    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 4),
          child: Row(
            children: [
              Expanded(child: Text(_status)),
              TextButton(
                // The new speed applies from the next sentence.
                onPressed: ready
                    ? () => setState(
                      () => _speed = (_speed + 1) % _speeds.length,
                )
                    : null,
                child: Text('${_speeds[_speed]}x'),
              ),
              IconButton(
                tooltip: _playing ? 'Pause' : 'Resume',
                onPressed: !ready ? null : (_playing ? _pause : _play),
                icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
              ),
              IconButton(
                tooltip: 'Stop',
                onPressed: widget.onClose,
                icon: const Icon(Icons.stop_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}