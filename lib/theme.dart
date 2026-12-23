part of 'main.dart';

class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.ink, required this.green, required this.red, required this.amber, required this.muted, required this.paper, required this.outline, required this.mint, required this.rose, required this.sand, required this.card, required this.accent, required this.accentTint,
  });
  final Color ink, green, red, amber, muted, paper, outline, mint, rose, sand, card, accent, accentTint;

  static const light = Palette(
    ink: Color(0xff171a33),
    green: Color(0xff136c4a),
    red: Color(0xffb23a3f),
    amber: Color(0xff8a5212),
    muted: Color(0xff5f6482),
    paper: Color(0xfff6f7fb),
    outline: Color(0xffe5e7f0),
    mint: Color(0xffe3f3ec),
    rose: Color(0xfffbecec),
    sand: Color(0xfffff2dc),
    card: Color(0xffffffff),
    accent: Color(0xff4448b8),
    accentTint: Color(0xffeaebfa),
  );

  static const dark = Palette(
    ink: Color(0xffeceefb),
    green: Color(0xff5ccb9a),
    red: Color(0xffff9a93),
    amber: Color(0xfff0bd74),
    muted: Color(0xffa2a7c4),
    paper: Color(0xff0f1020),
    outline: Color(0xff2c2f48),
    mint: Color(0xff173329),
    rose: Color(0xff3a2224),
    sand: Color(0xff352a18),
    card: Color(0xff191b30),
    accent: Color(0xffaeb2ff),
    accentTint: Color(0xff262950),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 || other == null ? this : other;
}

extension PaletteContext on BuildContext {
  Palette get colors => Theme.of(this).extension<Palette>()!;
}

const amountFeatures = [FontFeature.tabularFigures()];

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final c = dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme.fromSeed(seedColor: Palette.light.accent, brightness: brightness).copyWith(
    primary: c.accent,
    onPrimary: dark ? c.paper : Colors.white,
    surface: c.paper,
    onSurface: c.ink,
    onSurfaceVariant: c.muted,
    surfaceContainerLow: c.card,
    surfaceContainerHigh: c.card,
    outlineVariant: c.outline,
    error: c.red,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  const buttonText = TextStyle(fontWeight: FontWeight.w700, fontSize: 15);
  OutlineInputBorder field(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: color, width: width),
  );
  TextStyle? heavy(TextStyle? style, double spacing) =>
      style?.copyWith(color: c.ink, fontWeight: FontWeight.w800, letterSpacing: spacing);

  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.paper,
    textTheme: base.textTheme.copyWith(
      headlineMedium: heavy(base.textTheme.headlineMedium, -0.8),
      headlineSmall: heavy(base.textTheme.headlineSmall, -0.5),
      titleLarge: heavy(base.textTheme.titleLarge, -0.4),
      titleMedium: heavy(base.textTheme.titleMedium, -0.2),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.paper,
      foregroundColor: c.ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: c.ink, fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      indicatorColor: c.accentTint,
      height: 68,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: rounded, textStyle: buttonText, minimumSize: const Size(64, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: rounded, textStyle: buttonText, minimumSize: const Size(64, 48),
        side: BorderSide(color: c.outline), backgroundColor: c.card,
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(textStyle: buttonText)),
    chipTheme: ChipThemeData(
      backgroundColor: c.card,
      selectedColor: c.ink,
      checkmarkColor: c.paper,
      showCheckmark: false,
      side: BorderSide(color: c.outline),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected) ? c.paper : c.ink,
        ),
        fontWeight: FontWeight.w700,
        fontSize: 13,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.ink,
      actionTextColor: dark ? Palette.light.accent : const Color(0xffc3c6ff),
      shape: rounded,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: field(c.outline),
      enabledBorder: field(c.outline),
      focusedBorder: field(c.accent, 1.5),
    ),
    dividerTheme: DividerThemeData(color: c.outline, space: 1, thickness: 1),
  );
}
