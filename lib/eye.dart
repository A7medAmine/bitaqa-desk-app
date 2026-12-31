import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'icons.dart';
import 'native.dart';
import 'theme.dart';

/// The camera, open only while its screen is in front.
class Eye extends ChangeNotifier with WidgetsBindingObserver {
  Eye(this.quality, {this.onFrame}) {
    WidgetsBinding.instance.addObserver(this);
    open();
  }

  final ResolutionPreset quality;
  final void Function(CameraImage)? onFrame;

  /// One camera at a time, one step at a time. A new screen takes it from the old one, which may still be fading out:
  /// if the old one let go later, it would take the new one's picture with it.
  static Future<void> _turn = Future.value();
  static Eye? _holder;

  /// Every test has a clock of its own, and the next test would wait for the last one's.
  @visibleForTesting
  static void reset() {
    _turn = Future.value();
    _holder = null;
  }

  CameraController? _cam;
  bool _wanted = false, _gone = false, _resting = false, torch = false, busy = false;
  double _zoom = 1;

  /// Why there is no picture: 'denied', 'none' (no camera), or null.
  String? problem;

  CameraController? get cam => (_cam?.value.isInitialized ?? false) ? _cam : null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_resting) open(ask: false);
    if (state == AppLifecycleState.paused) _close();
  }

  /// Another screen of the app needs the camera.
  Future<void> rest() {
    _resting = true;
    return _close();
  }

  void wake({bool ask = true}) {
    _resting = false;
    open(ask: ask);
  }

  /// Closing Android's question about the camera also counts as coming back to the app. [ask] false: a person who just
  /// said no is not asked again by itself.
  Future<void> open({bool ask = true}) {
    _wanted = true;
    return _turn = _turn.then((_) async {
      if (!_wanted || _gone || _cam != null) return;
      if (!ask && problem == 'denied' && !await Native.allowed()) return;
      if (_holder != this) await _holder?._letGo();
      _holder = this;
      try {
        final all = await availableCameras();
        if (all.isEmpty) throw CameraException('none', '');
        final back = all.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => all.first);
        final c = CameraController(back, quality, enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
        await c.initialize();
        // The phone lies flat over the card, so its idea of "upright" jumps around. Ours doesn't.
        await c.lockCaptureOrientation();
        await c.setFlashMode(FlashMode.off);
        if (onFrame != null) await c.startImageStream(onFrame!);
        _cam = c;
        problem = null;
        torch = false;
        await zoom(_zoom);
      } on CameraException catch (e) {
        problem = e.code.startsWith('CameraAccess') ? 'denied' : 'none';
      }
      if (!_gone) notifyListeners();
    });
  }

  Future<void> _close() {
    _wanted = false;
    return _turn = _turn.then((_) async {
      if (!_wanted) await _letGo();
    });
  }

  Future<void> _letGo() async {
    final c = _cam;
    _cam = null;
    if (_holder == this) _holder = null;
    if (!_gone) notifyListeners();
    try {
      await c?.dispose();
    } on Exception catch (_) {} // it was already gone
  }

  /// A little zoom keeps the phone far enough from the card to focus, and its shadow off it.
  Future<void> zoom(double z) async {
    _zoom = z;
    final c = cam;
    if (c == null) return;
    try {
      await c.setZoomLevel(z.clamp(await c.getMinZoomLevel(), await c.getMaxZoomLevel()));
    } on CameraException catch (_) {} // this phone can't
  }

  Future<void> light() async {
    final c = cam;
    if (c == null) return;
    try {
      await c.setFlashMode(torch ? FlashMode.off : FlashMode.torch);
      torch = !torch;
    } on CameraException catch (_) {} // no light on this phone
    notifyListeners();
  }

  Future<void> focus(Offset at) async {
    try {
      await cam?.setFocusPoint(at);
      await cam?.setExposurePoint(at);
    } on CameraException catch (_) {} // it keeps focusing by itself
  }

  /// Takes the part of the picture inside [frame], a place on a preview that covers [screen].
  Future<(Uint8List, Uint8List)?> shoot(Rect frame, Size screen) async {
    final c = cam;
    if (c == null || busy) return null;
    busy = true;
    notifyListeners();
    try {
      final shown = cover(c, screen), file = await c.takePicture();
      final rect = Rect.fromLTRB(
        (frame.left - shown.left) / shown.width,
        (frame.top - shown.top) / shown.height,
        (frame.right - shown.left) / shown.width,
        (frame.bottom - shown.top) / shown.height,
      );
      return await Native.photo(file.path, rect: rect, aspect: shown.height / shown.width);
    } finally {
      busy = false;
      if (!_gone) notifyListeners();
    }
  }

  /// Where the whole preview lies when it covers the screen: it sticks out on two sides.
  static Rect cover(CameraController c, Size screen) {
    final p = c.value.previewSize!, w = p.shortestSide, h = p.longestSide;
    final k = screen.width / w > screen.height / h ? screen.width / w : screen.height / h;
    return Rect.fromCenter(center: screen.center(Offset.zero), width: w * k, height: h * k);
  }

  @override
  void dispose() {
    _gone = true;
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }
}

/// The live picture over the whole screen, or how to get it.
class EyeView extends StatelessWidget {
  const EyeView(this.eye, {super.key, required this.window});
  final Eye eye;

  /// Where a message fits.
  final Rect window;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: eye,
    builder: (context, _) {
      final c = eye.cam;
      return Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: C.ink),
          AnimatedSwitcher(
            duration: calm(context, 260),
            child:
                c == null
                    ? const SizedBox.expand()
                    : LayoutBuilder(
                      key: ObjectKey(c),
                      builder:
                          (context, box) => ClipRect(
                            child: OverflowBox(
                              maxWidth: double.infinity,
                              maxHeight: double.infinity,
                              child: SizedBox.fromSize(size: Eye.cover(c, box.biggest).size, child: CameraPreview(c)),
                            ),
                          ),
                    ),
          ),
        ],
      );
    },
  );
}

/// Shown in the window when the camera can't be used.
class EyeProblem extends StatelessWidget {
  const EyeProblem(this.eye, {super.key});
  final Eye eye;

  Future<void> _allow() async {
    final asked = Stopwatch()..start();
    await eye.open();
    // Android refused without asking: only its settings can change that.
    if (eye.problem == 'denied' && asked.elapsedMilliseconds < 500) await Native.settings();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: eye,
    builder: (context, _) {
      if (eye.problem == null) return const SizedBox();
      final denied = eye.problem == 'denied';
      return Container(
        color: C.ink,
        padding: const EdgeInsets.all(20),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: 280,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Ico('camera', size: 30, color: Colors.white),
                const SizedBox(height: 10),
                Text(
                  denied ? 'Bitaqa takes the photos with the camera.' : 'The camera does not open. Another app may be using it.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 17),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: denied ? _allow : eye.open,
                  child: Text(denied ? 'Allow the camera' : 'Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
