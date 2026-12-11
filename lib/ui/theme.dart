import 'package:flutter/material.dart';

/// YapSafe design system. Two curated themes inspired by the brand logo.
class YS {
  // Dark palette
  static const darkBg = Color(0xFF0B1217);
  static const darkSurface = Color(0xFF111D25);
  static const darkElevated = Color(0xFF182730);
  static const darkText = Color(0xFFF0F5F7);
  static const darkText2 = Color(0xFF91A4B0);
  static const darkBorder = Color(0xFF263740);

  // Light palette
  static const lightBg = Color(0xFFF7F8FA);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightElevated = Color(0xFFF1F5F9);
  static const lightText = Color(0xFF17212B);
  static const lightText2 = Color(0xFF64748B);
  static const lightBorder = Color(0xFFE2E8F0);

  // Shared accents
  static const cyan = Color(0xFF52E5DF);
  static const crypt = Color(0xFFA49AFF);
  static const network = Color(0xFF6BA8FF);
  static const success = Color(0xFF43C997);
  static const warning = Color(0xFFE9B65D);
  static const error = Color(0xFFF16C75);
  static const teal = Color(0xFF087F8C);
  static const mono = TextStyle(fontFamily: 'monospace');

  static ThemeData theme(Brightness b) {
    final dark = b == Brightness.dark;
    final bg = dark ? darkBg : lightBg;
    final surface = dark ? darkSurface : lightSurface;
    final elevated = dark ? darkElevated : lightElevated;
    final text = dark ? darkText : lightText;
    final text2 = dark ? darkText2 : lightText2;
    final border = dark ? darkBorder : lightBorder;
    final primary = dark ? cyan : teal;

    final scheme = ColorScheme(
      brightness: b,
      primary: primary,
      onPrimary: dark ? const Color(0xFF04211F) : Colors.white,
      secondary: dark ? crypt : const Color(0xFF6558C7),
      onSecondary: dark ? const Color(0xFF12093A) : Colors.white,
      error: error,
      onError: Colors.white,
      surface: surface,
      onSurface: text,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: surface,
      dividerColor: border,
      fontFamily: 'Roboto',
    );

    OutlineInputBorder ob(Color c, [double r = 10]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(r),
          borderSide: BorderSide(color: c),
        );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: text,
        displayColor: text,
        fontFamily: 'Roboto',
      ),
      cardTheme: CardThemeData(
        color: elevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: border),
        ),
        margin: EdgeInsets.zero,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        foregroundColor: text,
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? darkBg : Colors.white,
        isDense: true,
        border: ob(border),
        enabledBorder: ob(border),
        focusedBorder: ob(primary, 10),
        labelStyle: TextStyle(color: text2),
        hintStyle: TextStyle(color: text2.withValues(alpha: 0.7)),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: elevated,
        side: BorderSide(color: border),
        labelStyle: TextStyle(color: text2),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: elevated,
        contentTextStyle: TextStyle(color: text),
        behavior: SnackBarBehavior.floating,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        textStyle: TextStyle(color: text, fontSize: 12),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: dark ? 0.16 : 0.12),
        selectedIconTheme: IconThemeData(color: primary),
        unselectedIconTheme: IconThemeData(color: text2),
        selectedLabelTextStyle: TextStyle(color: primary, fontSize: 11),
        unselectedLabelTextStyle: TextStyle(color: text2, fontSize: 11),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(text2.withValues(alpha: 0.3)),
        radius: const Radius.circular(8),
      ),
    );
  }
}

/// Semantic color helpers resolved from the active theme.
class YColor {
  final bool dark;
  const YColor(this.dark);
  Color get bg => dark ? YS.darkBg : YS.lightBg;
  Color get surface => dark ? YS.darkSurface : YS.lightSurface;
  Color get elevated => dark ? YS.darkElevated : YS.lightElevated;
  Color get text => dark ? YS.darkText : YS.lightText;
  Color get text2 => dark ? YS.darkText2 : YS.lightText2;
  Color get border => dark ? YS.darkBorder : YS.lightBorder;
  Color get primary => dark ? YS.cyan : YS.teal;
  Color get crypt => dark ? YS.crypt : const Color(0xFF6558C7);
  Color get network => dark ? YS.network : const Color(0xFF3276D2);
  static const success = YS.success;
  static const warning = YS.warning;
  static const error = YS.error;
}

extension YsContext on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  YColor get yc => YColor(isDark);
}
