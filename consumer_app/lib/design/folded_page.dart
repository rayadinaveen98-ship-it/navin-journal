import 'package:flutter/material.dart';

/// Paints the original approved light/dark SVG geometry without network assets.
/// Source: prototype/brand/folded-page-approved.svg and folded-page-dark.svg.
class FoldedPage extends StatelessWidget {
  const FoldedPage({super.key, this.size = 64, this.animate = false,
    this.decorative = false});
  final double size;
  final bool animate, decorative;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final motion = animate && !MediaQuery.disableAnimationsOf(context);
    final mark = TweenAnimationBuilder<double>(
      tween: Tween(begin: motion ? 0.0 : 1.0, end: 1.0),
      duration: motion ? const Duration(milliseconds: 850) : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => CustomPaint(
        size: Size.square(size), painter: _FoldedPagePainter(dark, progress),
      ),
    );
    return decorative ? ExcludeSemantics(child: mark) :
      Semantics(image: true, label: 'Folded Page journal emblem', child: mark);
  }
}

class _FoldedPagePainter extends CustomPainter {
  const _FoldedPagePainter(this.dark, this.progress);
  final bool dark;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 128, size.height / 128);
    Paint fill(Color c) => Paint()..color = c;
    Paint line(Color c, double width) => Paint()..color = c
      ..style = PaintingStyle.stroke..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawRRect(RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, 128, 128), const Radius.circular(31)),
      fill(dark ? const Color(0xFF25313A) : const Color(0xFF475A43)));
    final left = Path()..moveTo(25, 37)..cubicTo(39, 30, 51, 32, 63, 39)
      ..lineTo(63, 94)..cubicTo(51, 87, 38, 87, 25, 93)..close();
    final right = Path()..moveTo(65, 39)..cubicTo(77, 32, 89, 30, 103, 37)
      ..lineTo(103, 93)..cubicTo(90, 87, 77, 87, 65, 94)..close();
    // Open from the spine, without changing the final approved silhouette.
    canvas.save();
    canvas.translate(64, 0);
    canvas.scale(.05 + .95 * progress, 1);
    canvas.translate(-64, 0);
    canvas.drawPath(left, fill(dark ? const Color(0xFFF8F5EE) : const Color(0xFFFFFCF7)));
    canvas.drawPath(right, fill(dark ? const Color(0xFFCFD8D0) : const Color(0xFFEFE8DE)));
    canvas.drawLine(const Offset(64, 39), const Offset(64, 96),
      line(dark ? const Color(0xFF9AA69C) : const Color(0xFFD6CFBD), 2.5));
    final ruled = line(dark ? const Color(0xFF7E8D80) : const Color(0xFFA8AA97), 2);
    for (final y in [48.0, 58.0]) {
      canvas.drawPath(Path()..moveTo(36, y)..cubicTo(43, y-2, 50, y-1, 55, y+2), ruled);
    }
    for (final y in [50.0, 60.0]) {
      canvas.drawPath(Path()..moveTo(74, y)..cubicTo(80, y-3, 87, y-4, 93, y-2), ruled);
    }
    canvas.drawPath(Path()..moveTo(83, 30)..lineTo(95, 30)..lineTo(95, 49)
      ..lineTo(89, 45)..lineTo(83, 49)..close(),
      fill(dark ? const Color(0xFFDDA083) : const Color(0xFFC58B6D)));
    canvas.restore();
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _FoldedPagePainter oldDelegate) =>
    oldDelegate.dark != dark || oldDelegate.progress != progress;
}
