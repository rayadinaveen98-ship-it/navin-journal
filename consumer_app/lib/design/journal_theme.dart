import 'package:flutter/material.dart';

/// Approved Still Pages / Midnight Archive semantic palette.
/// No personal data is stored by the design layer.
@immutable
class JournalPalette extends ThemeExtension<JournalPalette> {
  const JournalPalette({
    required this.canvas,
    required this.paper,
    required this.subtle,
    required this.ink,
    required this.secondary,
    required this.action,
    required this.onAction,
    required this.clay,
    required this.stroke,
    required this.success,
    required this.error,
  });

  final Color canvas, paper, subtle, ink, secondary, action, onAction,
      clay, stroke, success, error;

  static const light = JournalPalette(
    canvas: Color(0xFFF8F5EE), paper: Color(0xFFFFFCF7),
    subtle: Color(0xFFEFE8DE), ink: Color(0xFF282923),
    secondary: Color(0xFF56594F), action: Color(0xFF475A43),
    onAction: Color(0xFFF8F5EE), clay: Color(0xFFA45E42),
    stroke: Color(0xFFDAD6CB), success: Color(0xFF3F6848),
    error: Color(0xFFA53835),
  );
  static const dark = JournalPalette(
    canvas: Color(0xFF15191C), paper: Color(0xFF1D2226),
    subtle: Color(0xFF272D31), ink: Color(0xFFF1EDE4),
    secondary: Color(0xFFB9C0B9), action: Color(0xFFAEBF9B),
    onAction: Color(0xFF15191C), clay: Color(0xFFD9A289),
    stroke: Color(0xFF3B4142), success: Color(0xFFA7D9B0),
    error: Color(0xFFFFADA6),
  );

  static JournalPalette of(BuildContext context) =>
      Theme.of(context).extension<JournalPalette>()!;

  @override
  JournalPalette copyWith({
    Color? canvas, Color? paper, Color? subtle, Color? ink,
    Color? secondary, Color? action, Color? onAction, Color? clay,
    Color? stroke, Color? success, Color? error,
  }) => JournalPalette(
    canvas: canvas ?? this.canvas, paper: paper ?? this.paper,
    subtle: subtle ?? this.subtle, ink: ink ?? this.ink,
    secondary: secondary ?? this.secondary, action: action ?? this.action,
    onAction: onAction ?? this.onAction, clay: clay ?? this.clay,
    stroke: stroke ?? this.stroke, success: success ?? this.success,
    error: error ?? this.error,
  );

  @override
  JournalPalette lerp(covariant JournalPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return JournalPalette(
      canvas: mix(canvas, other.canvas), paper: mix(paper, other.paper),
      subtle: mix(subtle, other.subtle), ink: mix(ink, other.ink),
      secondary: mix(secondary, other.secondary),
      action: mix(action, other.action), onAction: mix(onAction, other.onAction),
      clay: mix(clay, other.clay), stroke: mix(stroke, other.stroke),
      success: mix(success, other.success), error: mix(error, other.error),
    );
  }
}

@immutable
class JournalReadingStyle extends ThemeExtension<JournalReadingStyle> {
  const JournalReadingStyle(this.size);
  final double size;
  @override JournalReadingStyle copyWith({double? size}) => JournalReadingStyle(size ?? this.size);
  @override JournalReadingStyle lerp(covariant JournalReadingStyle? other, double t) =>
    other == null ? this : JournalReadingStyle(size + (other.size - size) * t);
}

/// Font assets require a licensed, bundled set before final visual signoff.
/// Until then Android's platform serif and sans fallback are used offline.
abstract final class JournalTheme {
  // Decorative card strokes stay subtle; actionable boundaries need contrast.
  static Color controlOutline(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF7C8886) : const Color(0xFF85877B);
  static const double touchTarget = 48;
  static const double pageWidth = 720;
  static const double compactBreakpoint = 600;
  static const double expandedBreakpoint = 840;
  static const Duration transition = Duration(milliseconds: 180);

  static ThemeData light({double readingSize = 18}) => _make(Brightness.light, JournalPalette.light, readingSize);
  static ThemeData dark({double readingSize = 18}) => _make(Brightness.dark, JournalPalette.dark, readingSize);

  static ThemeData _make(Brightness brightness, JournalPalette p, double readingSize) {
    final base = ThemeData(
      useMaterial3: true, brightness: brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: p.action, brightness: brightness,
      ).copyWith(
        primary: p.action, onPrimary: p.onAction,
        secondary: p.secondary, onSecondary: p.canvas,
        surface: p.paper, onSurface: p.ink,
        onSurfaceVariant: p.secondary, outline: controlOutline(brightness),
        error: p.error, onError: p.canvas,
      ),
      scaffoldBackgroundColor: p.canvas,
      extensions: <ThemeExtension<dynamic>>[p, JournalReadingStyle(readingSize)],
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
    final ui = base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink);
    return base.copyWith(
      textTheme: ui.copyWith(
        headlineLarge: TextStyle(fontFamily: 'serif', fontSize: 32,
          height: 1.2, color: p.ink),
        headlineMedium: TextStyle(fontFamily: 'serif', fontSize: 28,
          height: 1.25, color: p.ink),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600,
          height: 1.35, color: p.ink),
        bodyLarge: TextStyle(fontSize: 17, height: 1.55, color: p.ink),
        bodyMedium: TextStyle(fontSize: 15, height: 1.5, color: p.ink),
        labelLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w600,
          color: p.ink),
      ),
      appBarTheme: AppBarTheme(backgroundColor: p.canvas, foregroundColor: p.ink,
        elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: p.action, foregroundColor: p.onAction,
        minimumSize: const Size(48, touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
        foregroundColor: p.action, side: BorderSide(color: controlOutline(brightness)),
        minimumSize: const Size(48, touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      )),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: p.paper, labelStyle: TextStyle(color: p.secondary),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: controlOutline(brightness))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: controlOutline(brightness))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.action, width: 2)),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(
        minimumSize: const Size(touchTarget, touchTarget),
        tapTargetSize: MaterialTapTargetSize.padded)),
      dividerTheme: DividerThemeData(color: p.stroke, thickness: 1),
    );
  }

  static TextStyle reading(BuildContext context, {double? size}) =>
    TextStyle(fontFamily: 'serif', fontSize: size ?? Theme.of(context).extension<JournalReadingStyle>()?.size ?? 18, height: 1.65,
      color: JournalPalette.of(context).ink);

  static Duration motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : transition;
}
