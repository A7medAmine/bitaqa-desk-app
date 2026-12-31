import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cards.dart';
import 'check_screen.dart';
import 'theme.dart';

/// Shows [photo] before it goes to the PC. True: use it. False: take it again.
Future<bool> look(BuildContext context, Side side, Uint8List photo) async {
  await precacheImage(MemoryImage(photo), context);
  if (!context.mounted) return false;
  final keep = await Navigator.push(
    context,
    PageRouteBuilder<bool>(
      transitionDuration: calm(context, 180),
      reverseTransitionDuration: calm(context, 180),
      pageBuilder: (_, _, _) => LookScreen(side, photo),
      transitionsBuilder: (_, shown, _, child) => FadeTransition(opacity: shown, child: child),
    ),
  );
  return keep ?? false; // Android's back button
}

/// The photo just taken, big enough to see whether it is sharp. The camera stays open behind it.
class LookScreen extends StatefulWidget {
  const LookScreen(this.side, this.photo, {super.key});
  final Side side;
  final Uint8List photo;

  @override
  State<LookScreen> createState() => _LookScreenState();
}

class _LookScreenState extends State<LookScreen> {
  late final _image = MemoryImage(widget.photo);

  @override
  void dispose() {
    _image.evict(); // no big picture of a card stays behind in Flutter's cache
    super.dispose();
  }

  void _say(bool keep) {
    if (ModalRoute.of(context)?.isCurrent != true) return; // the second of two quick taps
    HapticFeedback.selectionClick();
    Navigator.pop(context, keep);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context), low = pad.bottom > 10 ? pad.bottom : 10.0;
    final (title, hint) = switch (widget.side) {
      Side.front => ('Is the front sharp?', 'Every line readable, no glare'),
      Side.back => ('Is the back sharp?', 'The 3 code lines readable, no glare'),
      Side.receipt => ('Is the receipt sharp?', 'The whole sheet, every line readable'),
    };
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, pad.top + 18, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, height: 1.15)),
                ),
                const SizedBox(height: 4),
                Text(hint, style: const TextStyle(color: Color(0xffdfe4ec), fontSize: 17)),
              ],
            ),
          ),
          Expanded(
            child: ClipRect(
              child: InteractiveViewer(
                maxScale: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Image(image: _image, fit: BoxFit.contain, gaplessPlayback: true, semanticLabel: 'The photo you took'),
                ),
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8 + low),
            child: Row(
              children: [
                Expanded(child: OutlinedButton(style: snug, onPressed: () => _say(false), child: const Text('Retake'))),
                const SizedBox(width: 12),
                Expanded(child: FilledButton(style: snug, onPressed: () => _say(true), child: const Text('Use photo'))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
