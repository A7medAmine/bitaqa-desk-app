import 'dart:math';

import 'package:flutter/material.dart';

import 'cards.dart';
import 'theme.dart';

/// Darkens everything but the window where the card goes.
class Scrim extends CustomPainter {
  const Scrim(this.window, this.radius);
  final Rect window;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final hole = RRect.fromRectAndRadius(window, Radius.circular(radius));
    canvas.drawDRRect(
      RRect.fromRectAndRadius((Offset.zero & size).inflate(1), Radius.zero),
      hole,
      Paint()..color = const Color(0xc7141a26),
    );
  }

  @override
  bool shouldRepaint(Scrim old) => old.window != window || old.radius != radius;
}

/// The faint outline of what belongs in the window: the photo box and lines of the front, the 3 code lines of the
/// back, or a sheet of paper. It says which side is wanted and which way up.
class Ghost extends CustomPainter {
  const Ghost(this.side, {required this.radius, this.alarm = false});
  final Side side;
  final double radius;
  final bool alarm;

  // Where things are printed on the front, as fractions of the card (from the desk's own reading template).
  static const _front = [
    Rect.fromLTRB(.30, .035, .80, .075), Rect.fromLTRB(.36, .125, .67, .16), //
    Rect.fromLTRB(.29, .228, .49, .262),
    Rect.fromLTRB(.60, .272, .97, .306), Rect.fromLTRB(.65, .337, .97, .371), Rect.fromLTRB(.65, .405, .97, .439),
    Rect.fromLTRB(.41, .575, .97, .612), Rect.fromLTRB(.68, .64, .97, .674), Rect.fromLTRB(.68, .74, .97, .774),
    Rect.fromLTRB(.62, .852, .97, .886), Rect.fromLTRB(.66, .915, .97, .949),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final soft = Paint()..color = const Color(0x33ffffff);
    void bar(Rect f) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(f.left * size.width, f.top * size.height, f.right * size.width, f.bottom * size.height),
        const Radius.circular(3),
      ),
      soft,
    );
    switch (side) {
      case Side.front:
        _front.forEach(bar);
        final box = Rect.fromLTRB(.035 * size.width, .36 * size.height, .29 * size.width, .955 * size.height);
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(6)));
        canvas.drawRect(box, Paint()..color = const Color(0x1affffff));
        canvas.drawCircle(box.center.translate(0, -box.height * .13), box.width * .23, soft);
        canvas.drawOval(
          Rect.fromCenter(center: box.bottomCenter.translate(0, box.height * .04), width: box.width * .86, height: box.height * .62),
          soft,
        );
        canvas.restore();
      case Side.back:
        final pen =
            Paint()
              ..color = const Color(0x8cffffff)
              ..style = PaintingStyle.stroke
              ..strokeWidth = max(1.4, size.width / 210)
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round;
        final step = size.width * .9 / 30, w = step * .42, h = size.height * .034, path = Path();
        for (var row = 0; row < 3; row++) {
          for (var i = 0; i < 30; i++) {
            final x = size.width * .05 + step * (i + .5), y = size.height * (.70 + row * .1);
            path
              ..moveTo(x + w / 2, y - h)
              ..lineTo(x - w / 2, y)
              ..lineTo(x + w / 2, y + h);
          }
        }
        canvas.drawPath(path, pen);
      case Side.receipt:
        bar(const Rect.fromLTRB(.25, .05, .75, .07));
        bar(const Rect.fromLTRB(.35, .09, .65, .11));
        for (var i = 0; i < 9; i++) {
          final y = .2 + i * .075;
          bar(Rect.fromLTRB(i.isEven ? .3 : .42, y, .92, y + .02));
        }
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      Paint()
        ..color = alarm ? C.warnEdge : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(Ghost old) => old.side != side || old.alarm != alarm || old.radius != radius;
}

/// Turns over like a card when its child changes.
class Flip extends StatelessWidget {
  const Flip({super.key, required this.child});

  /// Needs a key of its own.
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: calm(context, 460),
    switchInCurve: Curves.easeInOutCubic,
    switchOutCurve: Curves.easeInOutCubic,
    layoutBuilder: (now, before) => Stack(fit: StackFit.expand, children: [...before, if (now != null) now]),
    transitionBuilder:
        (side, turn) => AnimatedBuilder(
          animation: turn,
          child: side,
          builder: (context, side) {
            final t = turn.value;
            if (t <= .5) return const SizedBox();
            final coming = side!.key == child.key;
            return Transform(
              alignment: Alignment.center,
              transform:
                  Matrix4.identity()
                    ..setEntry(3, 2, .0011)
                    ..rotateY((1 - t) * pi * (coming ? 1 : -1)),
              child: side,
            );
          },
        ),
    child: child,
  );
}

/// The blue line that sweeps over a photo while the PC reads it, as on the desk.
class Sweep extends StatefulWidget {
  const Sweep({super.key});

  @override
  State<Sweep> createState() => _SweepState();
}

class _SweepState extends State<Sweep> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return ColoredBox(color: C.blue.withValues(alpha: .22));
    return RepaintBoundary(child: CustomPaint(painter: _Line(CurvedAnimation(parent: _move, curve: Curves.easeInOut))));
  }
}

class _Line extends CustomPainter {
  _Line(this.at) : super(repaint: at);
  final Animation<double> at;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * (.02 + .96 * at.value),
        glow = Rect.fromCenter(center: Offset(x, size.height / 2), width: 46, height: size.height);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = LinearGradient(
          colors: [C.blue.withValues(alpha: 0), C.blue.withValues(alpha: .38), C.blue.withValues(alpha: 0)],
        ).createShader(glow),
    );
    canvas.drawRect(Rect.fromCenter(center: Offset(x, size.height / 2), width: 3, height: size.height), Paint()..color = C.blue);
  }

  @override
  bool shouldRepaint(_Line old) => old.at != at;
}
