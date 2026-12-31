import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'card_frame.dart';
import 'cards.dart';
import 'check_screen.dart';
import 'eye.dart';
import 'icons.dart';
import 'link.dart';
import 'look_screen.dart';
import 'native.dart';
import 'pair_screen.dart';
import 'scanner.dart';
import 'settings.dart';
import 'sheets.dart';
import 'theme.dart';
import 'words.dart';

/// The one screen of every day: the camera with a window shaped like the card, and a tray with the photos taken.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.link, required this.cards, required this.settings});
  final Link link;
  final Cards cards;
  final Settings settings;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with TickerProviderStateMixin {
  final _eye = Eye(ResolutionPreset.ultraHigh);
  final _slots = {for (final s in Side.values) s: GlobalKey()};
  late final _fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 220), value: 1);

  /// The photo on its way from the window to its place in the tray.
  ({Uint8List thumb, Rect from, Rect to, Side side})? _flying;
  String? _problem;
  Offset? _focus;

  /// [_busy]: from the button until the photo is used or thrown away. [_scanning]: Google's scanner has the camera.
  bool _busy = false, _scanning = false, _away = false;

  Cards get _cards => widget.cards;
  Settings get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _cards.addListener(_zoom);
    _zoom();
    _camera();
  }

  @override
  void dispose() {
    _cards.removeListener(_zoom);
    _fly.dispose();
    _blink.dispose();
    _eye.dispose();
    super.dispose();
  }

  /// Only one camera can be open: ours makes room for another screen, and for the document scanner while it is in front.
  /// The scanner also works without our camera, so then nobody is asked again to allow it.
  void _camera() => _away || _scanning ? _eye.rest() : _eye.wake(ask: !_settings.scanner);

  /// Another screen in front of this one.
  Future<void> _visit(Widget screen) async {
    _away = true;
    _camera();
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
    _away = false;
    if (mounted) _camera();
  }

  Future<void> _pair() => _visit(PairScreen(widget.link));
  Future<void> _check(Scan scan) => _visit(CheckScreen(link: widget.link, cards: _cards, scan: scan));

  Future<void> _scan(Rect from) async {
    final side = _cards.step, who = _cards.now;
    if (side == null || _busy) return;
    setState(() {
      _problem = null;
      _busy = _scanning = true;
    });
    try {
      final (Uint8List, Uint8List)? shot;
      try {
        await _eye.rest();
        shot = await scan(card: side != Side.receipt);
      } finally {
        _scanning = false;
        if (mounted) _camera();
      }
      if (shot != null && mounted) await _taken(who, side, shot, from);
    } on NoScanner {
      _problem = 'The document scanner does not open. Check the internet once, or turn it off in Settings.';
    } on PlatformException catch (_) {
      _problem = 'The photo failed. Try again.';
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  bool? _near;
  void _zoom() {
    final near = !_cards.paper;
    if (near == _near) return;
    _near = near;
    unawaited(_eye.zoom(near ? 1.3 : 1));
  }

  Future<void> _shoot(Rect window, Size screen, {required double more}) async {
    final side = _cards.step, who = _cards.now;
    if (side == null || _busy) return;
    setState(() {
      _problem = null;
      _busy = true;
    });
    unawaited(HapticFeedback.lightImpact());
    unawaited(_blink.forward(from: 0));
    try {
      // A little more than the window: a card held slightly outside it is still whole.
      final shot = await _eye.shoot(window.inflate(window.width * more), screen);
      if (shot != null && mounted) await _taken(who, side, shot, window);
    } on Exception catch (_) {
      _problem = 'The photo failed. Try again.';
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  /// Nothing goes to the PC before the person has seen the photo and wants it.
  Future<void> _taken(Scan who, Side side, (Uint8List, Uint8List) shot, Rect from) async {
    final (photo, thumb) = shot;
    if (!await look(context, side, photo) || !mounted) return;
    if (_cards.now != who) {
      // Saved or deleted on the PC meanwhile. This photo must not end up with the next customer.
      setState(() => _problem = 'The PC finished that customer. This photo was not sent.');
      return;
    }
    final slot = _slots[side]!.currentContext?.findRenderObject() as RenderBox?;
    final still = MediaQuery.disableAnimationsOf(context);
    await precacheImage(MemoryImage(thumb), context);
    if (!mounted) return;
    _cards.take(side, photo, thumb);
    if (slot == null || !slot.attached || still) return;
    setState(() => _flying = (thumb: thumb, from: from, to: slot.localToGlobal(Offset.zero) & slot.size, side: side));
    await _fly.forward(from: 0).orCancel.catchError((_) {});
    if (mounted) setState(() => _flying = null);
  }

  Future<void> _gallery(Rect window) async {
    final side = _cards.step, who = _cards.now, picker = ImagePicker();
    if (side == null || _busy) return;
    setState(() {
      _problem = null;
      _busy = true;
    });
    try {
      final both = side == Side.front && _cards.now.shots.isEmpty;
      final files =
          both
              ? await picker.pickMultiImage(limit: 2, requestFullMetadata: false)
              : [await picker.pickImage(source: ImageSource.gallery, requestFullMetadata: false)].nonNulls.toList();
      for (final (i, f) in files.take(2).indexed) {
        final shot = await Native.photo(f.path);
        if (mounted) await _taken(who, i == 0 ? side : Side.back, shot, window);
      }
    } on PlatformException catch (e) {
      _problem = e.message ?? 'That photo can not be opened.';
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _touch(TapUpDetails t, Rect window, Size screen) async {
    final c = _eye.cam;
    if (c == null) return;
    final at = t.localPosition + window.topLeft, shown = Eye.cover(c, screen);
    setState(() => _focus = at);
    unawaited(_eye.focus(Offset((at.dx - shown.left) / shown.width, (at.dy - shown.top) / shown.height)));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted && _focus == at) setState(() => _focus = null);
  }

  (String, String) _ask(Side side) => switch (side) {
    Side.front => ('Front of the card', 'Fill the frame, no glare'),
    Side.back => ('Now the back', 'The 3 code lines must be sharp'),
    Side.receipt => ('Deposit receipt', 'The whole sheet, flat'),
  };

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    return Scaffold(
      body: LayoutBuilder(
        builder:
            (context, box) => ListenableBuilder(
              listenable: Listenable.merge([_cards, widget.link, _eye, _settings]),
              builder: (context, _) => _screen(context, box.biggest, pad),
            ),
      ),
    );
  }

  Widget _screen(BuildContext context, Size size, EdgeInsets pad) {
    final step = _cards.step, now = _cards.now, shot = step == null ? null : now.shots[step];
    final small = size.height < 700, slot = (size.height * .118).clamp(66.0, 112.0), low = max(pad.bottom, 10.0);
    final tray = 16 + slot + 12 + 78 + 8 + 44 + 8 + low;

    // The window: as wide as the screen allows for a card, as tall as it allows for a sheet of paper.
    final top = pad.top + (small ? 50 : 58), room = Rect.fromLTRB(16, top + 40, size.width - 16, size.height - tray - 62);
    final shape = step == Side.receipt ? .72 : cardShape, w = min(room.width, room.height * shape);
    final window = Rect.fromCenter(center: room.center, width: w, height: w / shape), radius = step == Side.receipt ? 10.0 : w * .037;

    // Without the outline, everything above the tray is the photo, and the words need a dark ground of their own. The
    // document scanner finds the card by itself, so it needs no outline either.
    final scanner = _settings.scanner, plain = (scanner || !_settings.outline) && step != null;
    final area = plain ? Rect.fromLTRB(0, 0, size.width, size.height - tray + 22) : null;

    var (title, hint) = step == null ? ('', '') : _ask(step);
    if (scanner && step != null) hint = _scanning ? 'One moment…' : 'Press the button, the edges are found by themselves';
    final failed = shot?.way == Way.failed, trouble = _problem ?? (failed ? shot!.problem : null);

    return TweenAnimationBuilder<Rect?>(
      tween: RectTween(end: window),
      duration: calm(context, 340),
      curve: Curves.easeInOutCubic,
      builder: (context, at, _) {
        final hole = at ?? window;
        return Stack(
          children: [
            Positioned.fill(child: RepaintBoundary(child: EyeView(_eye, window: window))),
            if (!plain) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: Scrim(hole, radius)))),
            Positioned.fromRect(
              rect: area ?? hole,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp:
                    step != null
                        ? (t) => _touch(t, area ?? hole, size)
                        : _canCheck(now, widget.link)
                        ? (_) => _check(now)
                        : null,
              ),
            ),
            Positioned.fromRect(
              rect: hole,
              child: IgnorePointer(
                ignoring: step == null || _eye.problem == null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (step != null) ClipRRect(borderRadius: BorderRadius.circular(radius), child: EyeProblem(_eye)),
                    IgnorePointer(
                      ignoring: step != null,
                      child: Flip(
                        child:
                            step == null
                                ? _Result(now, widget.link, radius, key: const ValueKey('result'))
                                : plain || _eye.problem != null
                                ? SizedBox(key: ValueKey('none$step'))
                                : CustomPaint(key: ValueKey(step), painter: Ghost(step, radius: radius, alarm: failed)),
                      ),
                    ),
                    FadeTransition(
                      opacity: ReverseAnimation(_blink),
                      child: IgnorePointer(
                        child: DecoratedBox(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radius))),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_focus case final at?)
              Positioned.fromRect(
                rect: Rect.fromCircle(center: at, radius: 30),
                child: IgnorePointer(
                  child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2))),
                ),
              ),
            Positioned(
              left: plain ? 12 : 20,
              right: plain ? 12 : 20,
              top: plain ? top : null,
              bottom: plain ? null : size.height - hole.top + 10,
              child: IgnorePointer(
                child: _Words(
                  ground: plain,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      failed ? 'Take the ${step!.name} again' : title,
                      style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, height: 1.15),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: plain ? 12 : 20,
              right: plain ? 12 : 20,
              top: plain ? null : hole.bottom + 10,
              bottom: plain ? tray + 12 : null,
              child:
                  trouble != null && step != null
                      ? Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
                          decoration: BoxDecoration(color: C.warn, borderRadius: BorderRadius.circular(9)),
                          child: Text(
                            trouble,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: C.warnInk, fontSize: 15.5, height: 1.25),
                          ),
                        ),
                      )
                      : _Words(ground: plain, child: Text(hint, style: const TextStyle(color: Color(0xffdfe4ec), fontSize: 17))),
            ),
            Positioned(
              top: pad.top + (small ? 6 : 10),
              left: 12,
              right: 12,
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _PcPill(
                        widget.link,
                        onTap: () => widget.link.state == LinkState.refused ? _pair() : showPc(context, widget.link, pair: _pair),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_cards.past.isNotEmpty) ...[_PastPill(_cards, check: _check), const SizedBox(width: 8)],
                  Semantics(
                    button: true,
                    label: 'Settings',
                    child: _Pill(
                      onTap: () => showSettings(context, _settings),
                      children: const [Ico('settings', size: 20, color: Colors.white)],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: tray,
              child: _tray(context, step, scanner ? hole : area ?? hole, size, slot, low, plain),
            ),
            if (_flying case final f?)
              AnimatedBuilder(
                animation: _fly,
                builder: (context, child) {
                  final t = Curves.easeInOutCubic.transform(_fly.value), r = Rect.lerp(f.from, f.to, t)!;
                  return Positioned.fromRect(rect: r, child: child!);
                },
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(f.thumb, fit: BoxFit.cover, gaplessPlayback: true),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _tray(BuildContext context, Side? step, Rect window, Size size, double slot, double low, bool plain) {
    final scanner = _settings.scanner;
    final now = _cards.now, sides = _cards.paper ? const [Side.receipt] : const [Side.front, Side.back];
    final waiting = step == Side.back && now.shots[Side.front] != null && now.shots[Side.back] == null;
    return Container(
      decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      padding: EdgeInsets.fromLTRB(16, 16, 16, 8 + low),
      child: Column(
        children: [
          SizedBox(
            height: slot,
            child: Row(
              children: [
                for (final (i, side) in sides.indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: _Slot(
                      key: _slots[side],
                      side: side,
                      shot: _flying?.side == side ? null : now.shots[side],
                      next: step == side,
                      link: widget.link,
                      onTap: () => _cards.again(side),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 78,
            child: AnimatedSwitcher(
              duration: calm(context, 200),
              child:
                  step == null
                      ? Center(
                        key: const ValueKey('next'),
                        child: _After(
                          next: () {
                            HapticFeedback.selectionClick();
                            _cards.next();
                          },
                          check: _canCheck(now, widget.link) ? () => _check(now) : null,
                        ),
                      )
                      : Row(
                        key: const ValueKey('shoot'),
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          if (scanner)
                            const SizedBox.square(dimension: 54) // the scanner has a light of its own
                          else
                            _Round(
                              'zap',
                              _eye.torch ? 'Turn the light off' : 'Turn the light on',
                              on: _eye.torch,
                              onTap: _eye.cam == null ? null : _eye.light,
                            ),
                          _Shutter(
                            onTap:
                                scanner
                                    ? () => _scan(window)
                                    : _eye.cam == null
                                    ? null
                                    : () => _shoot(window, size, more: plain ? 0 : .07),
                            busy: _busy,
                          ),
                          _Round('image-plus', 'Choose a photo', onTap: () => _gallery(window)),
                        ],
                      ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 44,
            child: AnimatedSwitcher(
              duration: calm(context, 200),
              child:
                  waiting || _cards.repeating
                      ? Center(
                        key: const ValueKey('skip'),
                        child: TextButton(
                          onPressed: () => _cards.repeating ? _cards.again(step!) : _cards.next(),
                          child: Text(
                            _cards.repeating ? 'Keep the photo I have' : 'Continue without the back',
                            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      )
                      : _Choice(_cards, key: const ValueKey('choice')),
            ),
          ),
        ],
      ),
    );
  }
}

bool _canCheck(Scan s, Link link) => link.checks && s.fate == 'open' && s.arrived;

/// When every photo is taken.
class _After extends StatelessWidget {
  const _After({required this.next, required this.check});
  final VoidCallback next;
  final VoidCallback? check;

  @override
  Widget build(BuildContext context) {
    const text = Text('Next customer');
    if (check == null) return FilledButton(onPressed: next, child: text);
    return Row(
      children: [
        Expanded(child: OutlinedButton(style: snug, onPressed: next, child: text)),
        const SizedBox(width: 12),
        Expanded(child: FilledButton(style: snug, onPressed: check, child: const Text('Check and save'))),
      ],
    );
  }
}

/// White words over the camera.
class _Words extends StatelessWidget {
  const _Words({required this.ground, required this.child});
  final bool ground;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ground
          ? Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.fromLTRB(13, 7, 13, 8),
              decoration: BoxDecoration(color: const Color(0xd9141a26), borderRadius: BorderRadius.circular(12)),
              child: child,
            ),
          )
          : child;
}

/// The card has been turned over for the last time: what the PC says about it.
class _Result extends StatelessWidget {
  const _Result(this.scan, this.link, this.radius, {super.key});
  final Scan scan;
  final Link link;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final say = about(scan, link), reading = say.icon == 'refresh-cw';
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Material(
        color: Colors.white,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: const EdgeInsets.all(22),
              child: AnimatedSwitcher(
                duration: calm(context, 240),
                child: Align(
                  key: ValueKey(say.title),
                  alignment: Alignment.centerLeft,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!reading) ...[Ico(say.icon, size: 38, color: say.color), const SizedBox(height: 12)],
                      Semantics(
                        liveRegion: true,
                        child: Text(say.title, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700, height: 1.15)),
                      ),
                      const SizedBox(height: 5),
                      Text(say.more, style: const TextStyle(fontSize: 17, color: C.quiet, height: 1.35)),
                    ],
                  ),
                ),
              ),
            ),
            if (reading) const Sweep(),
          ],
        ),
      ),
    );
  }
}

/// One side of the card in the tray: empty, or its photo and how far it is.
class _Slot extends StatelessWidget {
  const _Slot({super.key, required this.side, required this.shot, required this.next, required this.link, required this.onTap});
  final Side side;
  final Shot? shot;
  final bool next;
  final Link link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = shot,
        name = switch (side) {
          Side.front => 'Front',
          Side.back => 'Back',
          Side.receipt => 'Receipt',
        };
    final color = switch (s?.way) {
      _ when next && s?.way != Way.failed => C.blue,
      Way.read => C.good,
      Way.failed => C.warnEdge,
      Way.sending => C.blue,
      _ => C.edge,
    };
    final (icon, state) = switch (s?.way) {
      null => ('', next ? 'wanted now' : 'not taken yet'),
      Way.waiting => (link.locked ? 'lock' : 'clock', 'waits for the PC'),
      Way.sending => ('', 'is being read'),
      Way.read => ('check', 'read'),
      Way.failed => ('triangle-alert', 'must be taken again'),
    };
    return Semantics(
      button: true,
      label: '$name, $state',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: calm(context, 200),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: next && s == null ? C.blueSoft : C.back, borderRadius: BorderRadius.circular(12)),
          foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: color, width: 2)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (s == null)
                Center(child: Text(name, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: next ? C.blue : C.quiet)))
              else ...[
                Image.memory(s.thumb, fit: BoxFit.cover, gaplessPlayback: true),
                if (s.way == Way.sending) const Sweep(),
                Positioned(
                  left: 7,
                  bottom: 7,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 3),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                    child: Text(name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  ),
                ),
                if (icon.isNotEmpty)
                  Positioned(
                    right: 7,
                    top: 7,
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: s.way == Way.waiting ? C.ink : color, shape: BoxShape.circle),
                      child: Ico(icon, size: 16, color: Colors.white),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Shutter extends StatefulWidget {
  const _Shutter({required this.onTap, required this.busy});
  final VoidCallback? onTap;
  final bool busy;

  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: 'Take the photo',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.busy ? null : widget.onTap,
        child: AnimatedOpacity(
          duration: calm(context, 200),
          opacity: on ? 1 : .35,
          child: Container(
            width: 78,
            height: 78,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.blue, width: 4)),
            padding: const EdgeInsets.all(5),
            child: AnimatedScale(
              duration: calm(context, 110),
              scale: _down || widget.busy ? .82 : 1,
              child: const DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: C.blue)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round(this.icon, this.name, {required this.onTap, this.on = false});
  final String icon, name;
  final VoidCallback? onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: name,
    onPressed: onTap,
    style: IconButton.styleFrom(fixedSize: const Size.square(54), backgroundColor: on ? C.ink : C.back, disabledBackgroundColor: C.back),
    icon: Ico(icon, size: 24, color: on ? Colors.white : (onTap == null ? C.edge : C.ink)),
  );
}

/// ID card or deposit receipt.
class _Choice extends StatelessWidget {
  const _Choice(this.cards, {super.key});
  final Cards cards;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: const Color(0xffeef0f4), borderRadius: BorderRadius.circular(11)),
    padding: const EdgeInsets.all(3),
    child: Stack(
      children: [
        AnimatedAlign(
          duration: calm(context, 220),
          curve: Curves.easeOutCubic,
          alignment: cards.paper ? Alignment.centerRight : Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: .5,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [BoxShadow(color: Color(0x26141a26), blurRadius: 2, offset: Offset(0, 1))],
              ),
            ),
          ),
        ),
        Row(
          children: [
            for (final (paper, name) in const [(false, 'ID card'), (true, 'Deposit receipt')])
              Expanded(
                child: Semantics(
                  button: true,
                  selected: cards.paper == paper,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      cards.choose(paper: paper);
                    },
                    child: Center(
                      child: Text(
                        name,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: cards.paper == paper ? C.ink : C.quiet),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.onTap, required this.children, this.color = const Color(0xd9141a26)});
  final VoidCallback onTap;
  final List<Widget> children;
  final Color color;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(99),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Row(mainAxisSize: MainAxisSize.min, children: children)),
      ),
    ),
  );
}

/// Always in view: is the PC there?
class _PcPill extends StatelessWidget {
  const _PcPill(this.link, {required this.onTap});
  final Link link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (mark, text) = switch (link.state) {
      LinkState.refused => (const Ico('triangle-alert', size: 18, color: Color(0xffffb4b0)), 'Scan the new QR code'),
      LinkState.online when link.locked => (const Ico('lock', size: 18, color: Color(0xffffd262)), 'The PC is locked'),
      LinkState.online => (const _Dot(), link.name),
      _ => (
        const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)),
        link.name.isEmpty ? 'Looking for the PC' : 'Looking for ${link.name}',
      ),
    };
    return Semantics(
      liveRegion: true,
      child: AnimatedSize(
        duration: calm(context, 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.centerLeft,
        child: _Pill(
          onTap: onTap,
          children: [
            mark,
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 10,
    child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0xff3ddc97))),
  );
}

class _PastPill extends StatelessWidget {
  const _PastPill(this.cards, {required this.check});
  final Cards cards;
  final void Function(Scan) check;

  @override
  Widget build(BuildContext context) {
    final bad = cards.past.where((s) => s.failed).length, n = cards.past.length, ink = bad > 0 ? C.warnInk : Colors.white;
    return _Pill(
      onTap: () => showPast(context, cards, check: check),
      color: bad > 0 ? C.warn : const Color(0xd9141a26),
      children: [
        Ico(bad > 0 ? 'triangle-alert' : 'id-card', size: 19, color: ink),
        const SizedBox(width: 8),
        Text(bad > 0 ? '$bad to retake' : '$n earlier', style: TextStyle(color: ink, fontSize: 16, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
