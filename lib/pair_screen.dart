import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'card_frame.dart';
import 'eye.dart';
import 'icons.dart';
import 'link.dart';
import 'native.dart';
import 'theme.dart';

/// The first screen: point at the QR code on the PC, once.
class PairScreen extends StatefulWidget {
  const PairScreen(this.link, {super.key});
  final Link link;

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  late final _eye = Eye(ResolutionPreset.high, onFrame: _look);
  bool _reading = false, _connecting = false;
  String? _problem;
  final _sinceLook = Stopwatch()..start();

  @override
  void dispose() {
    _eye.dispose();
    super.dispose();
  }

  Future<void> _look(CameraImage image) async {
    if (_reading || _connecting || !mounted || _sinceLook.elapsedMilliseconds < 120) return;
    _reading = true;
    try {
      final light = image.planes.first;
      final text = await Native.qr(light.bytes, light.bytesPerRow, image.width, image.height);
      if (text != null && mounted) await _connect(text);
    } on PlatformException catch (_) {
      // a frame that can't be read; the next one comes at once
    } finally {
      _reading = false;
      _sinceLook.reset();
    }
  }

  Future<void> _connect(String text) async {
    String? problem;
    try {
      final pairing = Pairing.scan(text);
      setState(() {
        _connecting = true;
        _problem = null;
      });
      unawaited(HapticFeedback.mediumImpact());
      await widget.link.pair(pairing);
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      return;
    } on Refused catch (e) {
      problem = e.message;
    } on Lost {
      problem = 'The PC does not answer. Is the phone on the same Wi-Fi? If Windows asked about the firewall, allow private networks.';
    } on Unknown {
      problem = 'This code was replaced by a newer one. Open Scan on the PC again.';
    }
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _problem = problem;
    });
    await Future<void>.delayed(const Duration(seconds: 2)); // time to read it before the same code is tried again
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest, space = size.height * .62 - pad.top - 56;
          final side = (size.width - 88).clamp(120.0, space.clamp(120.0, 340.0));
          final window = Rect.fromCenter(center: Offset(size.width / 2, pad.top + 48 + space / 2), width: side, height: side);
          return Stack(
            children: [
              Positioned.fill(child: EyeView(_eye, window: window)),
              Positioned.fill(child: CustomPaint(painter: Scrim(window, 22))),
              Positioned.fromRect(rect: window, child: ClipRRect(borderRadius: BorderRadius.circular(22), child: EyeProblem(_eye))),
              Positioned.fromRect(
                rect: window.inflate(1.5),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(23), border: Border.all(color: Colors.white, width: 3)),
                    child: _connecting ? ClipRRect(borderRadius: BorderRadius.circular(21), child: const Sweep()) : null,
                  ),
                ),
              ),
              if (Navigator.canPop(context))
                Positioned(
                  top: pad.top + 6,
                  left: 8,
                  child: IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.pop(context),
                    icon: const Ico('arrow-left', color: Colors.white),
                  ),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  width: double.infinity,
                  decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
                  padding: EdgeInsets.fromLTRB(22, 24, 22, 24 + pad.bottom),
                  child: AnimatedSize(
                    duration: calm(context, 220),
                    alignment: Alignment.topCenter,
                    curve: Curves.easeOutCubic,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _connecting ? 'Connecting…' : 'Connect to your PC',
                          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.2),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Open Bitaqa Desk on the PC and point the phone at the QR code on its Scan page. You do this once.',
                          style: TextStyle(fontSize: 17, color: C.quiet, height: 1.4),
                        ),
                        if (_problem != null)
                          Semantics(
                            liveRegion: true,
                            child: Container(
                              margin: const EdgeInsets.only(top: 16),
                              width: double.infinity,
                              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                              decoration: BoxDecoration(color: C.warn, borderRadius: BorderRadius.circular(10)),
                              child: Text(_problem!, style: const TextStyle(color: C.warnInk, fontSize: 16, height: 1.35)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
