import 'package:flutter/material.dart';

import '../app_brand.dart';

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size / 6),
    child: Image.asset(
      AppBrand.logoAsset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      semanticLabel: AppBrand.name,
      filterQuality: FilterQuality.high,
    ),
  );
}
