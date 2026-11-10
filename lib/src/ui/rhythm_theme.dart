import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

abstract final class RhythmColors {
  static const canvas = Color(0xFFF1F6F5);
  static const surface = Color(0xFFFFFFFF);
  static const waveSurface = Color(0xFFF9FCFB);
  static const border = Color(0xFFD8E5E2);
  static const ink = Color(0xFF182D2D);
  static const muted = Color(0xFF506765);
  static const accent = Color(0xFF006B60);
  static const mint = Color(0xFFD5F3EB);
  static const wave = Color(0xFF188674);
  static const waveSecondary = Color(0xFF416B9C);
  static const success = Color(0xFF197044);
  static const warning = Color(0xFF8B5000);
  static const danger = Color(0xFFB32642);
  static const dangerSurface = Color(0xFFFDEBF0);
}

final rhythmComponentTheme = ShadThemeData(
  brightness: Brightness.light,
  radius: BorderRadius.circular(8),
  textTheme: ShadTextTheme(family: 'Segoe UI').apply(
    fontFamilyFallback: const ['Microsoft YaHei UI', 'sans-serif'],
    fontSizeFactor: .94,
  ),
  colorScheme: ShadColorScheme.fromName('slate').copyWith(
    background: RhythmColors.surface,
    foreground: RhythmColors.ink,
    card: RhythmColors.surface,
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
    radius: BorderRadius.circular(12),
    shadows: const [
      BoxShadow(color: Color(0x08183D37), blurRadius: 10, offset: Offset(0, 2)),
    ],
  ),
);

Future<T?> showRhythmDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showShadDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierColor: const Color(0x50182D2D),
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
