import 'package:glass_kit/glass_kit.dart';

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

abstract final class RhythmColors {
  static const canvas = Color(0xFFEEF3FC);
  static const surface = Color(0xFFF9FBFF);
  static const waveSurface = Color(0xF4F8FBFF);
  static const glass = Color(0xA8FFFFFF);
  static const border = Color(0xBCC2CFE5);
  static const ink = Color(0xFF1E2A43);
  static const muted = Color(0xFF52647F);
  static const accent = Color(0xFF4554AA);
  static const mint = Color(0xFFE4E9FF);
  static const wave = Color(0xFF087E94);
  static const waveSecondary = Color(0xFF6362AF);
  static const success = Color(0xFF216E54);
  static const warning = Color(0xFF8E531A);
  static const danger = Color(0xFFAE2F51);
  static const dangerSurface = Color(0xFFFFEAF0);
}

const rhythmFontFamily = 'Noto Sans SC';
const _fontFallback = ['Microsoft YaHei UI', 'PingFang SC', 'Segoe UI'];
final _panelRadius = BorderRadius.circular(16);

final rhythmComponentTheme = ShadThemeData(
  brightness: Brightness.light,
  radius: BorderRadius.circular(10),
  textTheme: ShadTextTheme(
    family: rhythmFontFamily,
    p: const TextStyle(
      fontFamily: rhythmFontFamily,
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 1.45,
    ),
    small: const TextStyle(
      fontFamily: rhythmFontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      height: 1.4,
    ),
  ).apply(fontFamilyFallback: _fontFallback),
  colorScheme: ShadColorScheme.fromName('slate', brightness: Brightness.light)
      .copyWith(
        background: RhythmColors.surface,
        foreground: RhythmColors.ink,
        card: RhythmColors.glass,
        cardForeground: RhythmColors.ink,
        primary: RhythmColors.accent,
        primaryForeground: Colors.white,
        secondary: RhythmColors.mint,
        secondaryForeground: RhythmColors.accent,
        muted: RhythmColors.canvas,
        mutedForeground: RhythmColors.muted,
        accent: RhythmColors.mint,
        accentForeground: RhythmColors.accent,
        border: RhythmColors.border,
        input: RhythmColors.border,
        ring: RhythmColors.wave,
        destructive: RhythmColors.danger,
        destructiveForeground: Colors.white,
      ),
  cardTheme: ShadCardTheme(
    radius: _panelRadius,
    shadows: const [
      BoxShadow(color: Color(0x126187BA), blurRadius: 16, offset: Offset(0, 5)),
    ],
  ),
);

ThemeData rhythmMaterialTheme(BuildContext context, ThemeData base) {
  final colors = base.colorScheme.copyWith(
    brightness: Brightness.light,
    surface: RhythmColors.surface,
    surfaceContainer: RhythmColors.surface,
    surfaceContainerHigh: RhythmColors.surface,
    onSurface: RhythmColors.ink,
    onSurfaceVariant: RhythmColors.muted,
    primary: RhythmColors.accent,
    onPrimary: Colors.white,
    primaryContainer: RhythmColors.mint,
    onPrimaryContainer: RhythmColors.ink,
    secondary: RhythmColors.wave,
    onSecondary: Colors.white,
    secondaryContainer: RhythmColors.mint,
    onSecondaryContainer: RhythmColors.ink,
    outline: RhythmColors.muted,
    outlineVariant: RhythmColors.border,
    error: RhythmColors.danger,
    onError: Colors.white,
  );
  final text = base.textTheme.apply(
    fontFamily: rhythmFontFamily,
    fontFamilyFallback: _fontFallback,
    bodyColor: RhythmColors.ink,
    displayColor: RhythmColors.ink,
  );
  return base.copyWith(
    colorScheme: colors,
    splashFactory: NoSplash.splashFactory,
    canvasColor: RhythmColors.surface,
    scaffoldBackgroundColor: RhythmColors.canvas,
    textTheme: text.copyWith(
      headlineSmall: text.headlineSmall?.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: 0,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0,
      ),
      bodyMedium: text.bodyMedium?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0,
      ),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: RhythmColors.muted,
        height: 1.45,
        letterSpacing: 0,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: RhythmColors.border,
      thickness: 1,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      selectedColor: RhythmColors.accent,
      selectedTileColor: RhythmColors.mint.withValues(alpha: .8),
      titleTextStyle: text.bodyMedium?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 1.45,
        letterSpacing: 0,
      ),
      subtitleTextStyle: text.bodySmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0,
        color: RhythmColors.muted,
      ),
    ),
    cardTheme: CardThemeData(
      color: RhythmColors.glass,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: _panelRadius,
        side: const BorderSide(color: RhythmColors.border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: const BorderSide(color: RhythmColors.border),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: RhythmColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: RhythmColors.border),
      ),
    ),
  );
}

class RhythmBackdrop extends StatelessWidget {
  const RhythmBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFF2F5FF),
                RhythmColors.canvas,
                Color(0xFFF2EEFC),
              ],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-.83, -.77),
                radius: .76,
                colors: [Color(0xB9B8AFF5), Color(0x00B8AFF5)],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(.9, -.84),
                  radius: .82,
                  colors: [Color(0xBFA4DDF1), Color(0x00A4DDF1)],
                ),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(.53, 1.12),
                    radius: .67,
                    colors: [Color(0x81E6BAEF), Color(0x00E6BAEF)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}

class RhythmGlass extends StatelessWidget {
  const RhythmGlass({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GlassContainer.frostedGlass(
    borderRadius: _panelRadius,
    blur: 14,
    frostedOpacity: .06,
    elevation: 0,
    gradient: const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xC7FFFFFF), Color(0x84F7F9FF)],
    ),
    borderGradient: const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Colors.white, Color(0xB1C5D2E8)],
    ),
    boxShadow: const [
      BoxShadow(color: Color(0x126187BA), blurRadius: 24, offset: Offset(0, 6)),
    ],
    child: child,
  );
}

Future<T?> showRhythmDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showShadDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierColor: const Color(0x50334468),
  builder: builder,
);

// ShadSlider uses a controller for values that also change outside a drag.
class RhythmSlider extends StatefulWidget {
  const RhythmSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.max = 1,
    this.semanticFormatterCallback,
  });

  final double value;
  final double max;
  final ValueChanged<double>? onChanged;
  final String Function(double)? semanticFormatterCallback;

  @override
  State<RhythmSlider> createState() => _RhythmSliderState();
}

class _RhythmSliderState extends State<RhythmSlider> {
  late final ShadSliderController _controller = ShadSliderController(
    initialValue: widget.value.clamp(0, widget.max),
  );

  @override
  void didUpdateWidget(covariant RhythmSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.value = widget.value.clamp(0, widget.max);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ShadSlider(
    controller: _controller,
    max: widget.max,
    enabled: widget.onChanged != null,
    onChanged: widget.onChanged,
    semanticFormatterCallback: widget.semanticFormatterCallback,
  );
}
