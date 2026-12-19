import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Displays a vector score page at the current viewport scale.
class ScorePageView extends StatelessWidget {
  const ScorePageView({super.key, required this.svg, this.label});

  final String svg;
  final String? label;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    svg,
    fit: BoxFit.contain,
    semanticsLabel: label,
    errorBuilder: (_, _, _) => const Center(child: Text('无法显示这张谱例')),
  );
}
