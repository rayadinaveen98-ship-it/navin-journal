import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'folded_page.dart';
import 'journal_theme.dart';

/// Once per mounted application root, not a route or resume animation.
/// The destination builder is not invoked until the launch has completed.
/// The caller still owns all privacy / vault readiness checks.
class LivingBookLaunchGate extends StatefulWidget {
  const LivingBookLaunchGate({super.key, required this.preferencesReady,
    required this.destination});
  final bool preferencesReady;
  final WidgetBuilder destination;
  static const duration = Duration(milliseconds: 3400);
  @override
  State<LivingBookLaunchGate> createState() => _LivingBookLaunchGateState();
}

class _LivingBookLaunchGateState extends State<LivingBookLaunchGate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock;
  bool _started = false, _finished = false, _skipScheduled = false;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(vsync: this,
      duration: LivingBookLaunchGate.duration,
      animationBehavior: AnimationBehavior.preserve)
      ..addStatusListener(_status);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_finished) {
      setState(() => _finished = true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startIfReady();
  }

  @override
  void didUpdateWidget(covariant LivingBookLaunchGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    _startIfReady();
  }

  void _startIfReady() {
    if (_finished || !widget.preferencesReady) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _clock.stop();
      if (_skipScheduled) return;
      _skipScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_finished) setState(() => _finished = true);
      });
      return;
    }
    if (!_started && !_skipScheduled) {
      _started = true;
      _clock.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return widget.destination(context);
    final p = JournalPalette.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope(canPop: false, child: Scaffold(
      key: const ValueKey('living-book-launch'),
      backgroundColor: p.canvas,
      body: SafeArea(child: LayoutBuilder(builder: (context, bounds) {
        // Scrollable only when large type or small landscape height needs it.
        final size = math.min(260.0,
          math.min(math.max(96.0, bounds.maxWidth - 64),
                   math.max(96.0, bounds.maxHeight * .48)));
        return Center(child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: AnimatedBuilder(animation: _clock, builder: (context, _) {
            final t = reduced ? 1.0 : _clock.value;
            final emblem = _phase(t, 1900, 2600);
            final wordmark = _phase(t, 2300, 3100);
            final arrive = _phase(t, 0, 350);
            return Semantics(container: true, label: 'Navin Journal, opening',
              child: ExcludeSemantics(child: Column(
                mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: size, height: size, child: Stack(
                    alignment: Alignment.center, children: [
                      if (emblem < 1) Opacity(opacity: (1 - emblem) * arrive,
                        child: RepaintBoundary(child: CustomPaint(
                          size: Size.square(size),
                          painter: _LivingBookPainter(p, t)))),
                      if (emblem > 0) Opacity(opacity: emblem,
                        child: FoldedPage(size: size * .62, decorative: true)),
                    ])),
                  const SizedBox(height: 20),
                  // Reserve the final text height throughout the sequence.
                  Opacity(opacity: wordmark, child: Transform.translate(
                    offset: Offset(0, 9 * (1 - wordmark)),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('Navin Journal', textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                          fontSize: 36, letterSpacing: -.7, fontWeight: FontWeight.w400)),
                      const SizedBox(height: 12),
                      Text('Your life, quietly unfolding.',
                        textAlign: TextAlign.center,
                        style: JournalTheme.reading(context, size: 16)
                          .copyWith(color: p.secondary, fontStyle: FontStyle.italic)),
                    ]))),
                ])));
          }),
        ));
      })),
    ));
  }

  @override
  void dispose() {
    _clock.removeStatusListener(_status);
    _clock.dispose();
    super.dispose();
  }
}

double _phase(double t, int start, int end) => Curves.easeInOutCubic.transform(
  ((t * 3400 - start) / (end - start)).clamp(0.0, 1.0).toDouble());

/// Vector illustration of a cloth-bound book with a projected hinge and
/// curved turning leaf. No image decoding, network assets or private data.
/// The final brand mark is the unmodified approved FoldedPage widget.
class _LivingBookPainter extends CustomPainter {
  const _LivingBookPainter(this.p, this.t);
  final JournalPalette p;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 240, size.height / 240);
    final open = _phase(t, 350, 1900);
    final leaf = _phase(t, 650, 1850);
    final theta = open * math.pi;
    final projected = math.cos(theta);
    // Center closed book and gradually move its spine toward the center.
    final spine = 77.0 + 43 * open;
    const w = 76.0, y = 52.0, bottom = 166.0;
    final cloth = p.canvas == JournalPalette.dark.canvas
      ? const Color(0xFF46515C) : const Color(0xFF475A43);
    final paper = const Color(0xFFFFFCF7);
    final edge = const Color(0xFFD6CFBD);
    final ribbon = const Color(0xFFA45E42);
    Paint fill(Color c) => Paint()..color = c;
    Paint stroke(Color c, double width) => Paint()..color = c
      ..strokeWidth = width..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    // Bounded soft contact shadow, not a screen-wide blur.
    canvas.drawOval(Rect.fromCenter(center: Offset(120, 174),
      width: 88 + 78 * open, height: 12 + 5 * open),
      fill(p.ink.withValues(alpha: .12)));
    final back = RRect.fromRectAndRadius(
      Rect.fromLTRB(spine - 4, y - 4, spine + w + 5, bottom + 5),
      const Radius.circular(5));
    canvas.drawRRect(back, fill(cloth));
    // Right-hand page block, visible only as the cover lifts.
    final right = Path()..moveTo(spine, y + 4)
      ..cubicTo(spine + 23, y - 4, spine + 49, y - 6, spine + w, y + 1)
      ..lineTo(spine + w, bottom - 3)
      ..cubicTo(spine + 50, bottom - 10, spine + 24, bottom - 7, spine, bottom)
      ..close();
    canvas.drawPath(right, fill(edge));
    canvas.save();
    canvas.translate(0, -3);
    canvas.drawPath(right, fill(paper));
    for (var i = 0; i < 5; i++) {
      final lineY = y + 23 + i * 12.0;
      canvas.drawPath(Path()..moveTo(spine + 13, lineY)
        ..quadraticBezierTo(spine + 41, lineY - 5, spine + 62, lineY - 2),
        stroke(const Color(0xFFA8AA97).withValues(alpha: .55), .9));
    }
    canvas.restore();

    // Project a stiff front cover around its vertical spine. The small
    // sinusoidal lift supplies a hinge perspective rather than a flat squash.
    final outer = spine + (w + 4) * projected;
    final lift = math.sin(theta) * 10;
    final cover = Path()..moveTo(spine, y - 4)
      ..quadraticBezierTo((spine + outer) / 2, y - 8 - lift, outer, y - 3 - lift)
      ..lineTo(outer, bottom + 3 - lift)
      ..quadraticBezierTo((spine + outer) / 2, bottom - 2 - lift, spine, bottom + 4)
      ..close();
    canvas.drawPath(cover, fill(cloth));
    canvas.drawPath(cover, stroke(cloth.withValues(alpha: .9), 1));
    // Subtle woven rules clipped to the actual cover.
    canvas.save();
    canvas.clipPath(cover);
    for (var i = 0; i < 19; i++) {
      final yy = y - 14 + i * 7.0;
      canvas.drawLine(Offset(math.min(spine, outer), yy),
        Offset(math.max(spine, outer), yy),
        stroke(paper.withValues(alpha: .045), .7));
    }
    if (projected > .35) {
      canvas.drawLine(Offset(spine + 7 * projected, y + 1),
        Offset(spine + 7 * projected, bottom - 1),
        stroke(paper.withValues(alpha: .32), 1));
      final x1 = spine + 21 * projected, x2 = spine + 62 * projected;
      canvas.drawLine(Offset(x1, y + 45 - lift), Offset(x2, y + 45 - lift),
        stroke(paper.withValues(alpha: .7), 1.3));
      canvas.drawLine(Offset(x1, y + 51 - lift), Offset(spine + 49 * projected, y + 51 - lift),
        stroke(paper.withValues(alpha: .43), .9));
    }
    canvas.restore();

    // A separate flexible leaf follows the cover onto the left. Its
    // changing control points create an arcing paper edge and curved rules.
    if (leaf > 0 && open > .38) {
      final turn = leaf * math.pi;
      final tip = spine + (w - 2) * math.cos(turn);
      final bend = math.sin(turn) * 26;
      final page = Path()..moveTo(spine, y + 1)
        ..cubicTo(spine + (tip - spine) * .28, y - 8 - bend,
          spine + (tip - spine) * .74, y - 10 - bend, tip, y + 1 - bend)
        ..lineTo(tip, bottom - 5 - bend)
        ..cubicTo(spine + (tip - spine) * .73, bottom - 12 - bend,
          spine + (tip - spine) * .28, bottom - 9, spine, bottom - 3)
        ..close();
      canvas.drawPath(page, fill(paper));
      canvas.drawPath(page, stroke(edge, .8));
      if (leaf > .55) {
        for (var i = 0; i < 5; i++) {
          final yy = y + 22 + i * 12.0;
          canvas.drawPath(Path()..moveTo(spine + (tip - spine) * .18, yy - 2)
            ..quadraticBezierTo(spine + (tip - spine) * .51, yy - bend - 6,
              spine + (tip - spine) * .83, yy - bend - 1),
            stroke(const Color(0xFFA8AA97).withValues(alpha: .55), .9));
        }
      }
    }
    // Spine and cloth ribbon become fully visible as the book settles.
    canvas.drawLine(Offset(spine, y + 4), Offset(spine, bottom),
      stroke(edge, 1.4));
    final ribbonAlpha = _phase(t, 1300, 1900);
    final x = spine + 53;
    canvas.drawPath(Path()..moveTo(x, y - 3)..lineTo(x + 9, y - 3)
      ..lineTo(x + 9, y + 38)..lineTo(x + 4.5, y + 34)
      ..lineTo(x, y + 38)..close(),
      fill(ribbon.withValues(alpha: ribbonAlpha)));
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _LivingBookPainter oldDelegate) =>
    oldDelegate.p != p || oldDelegate.t != t;
}
