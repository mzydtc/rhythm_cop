import 'package:flutter/material.dart'
    show StatelessWidget, Widget, BuildContext, runApp, ThemeMode;
import 'package:shadcn_ui/shadcn_ui.dart';

import 'src/ui/home_page.dart';
import 'src/ui/rhythm_theme.dart';

void main() {
  runApp(const RhythmCopApp());
}

class RhythmCopApp extends StatelessWidget {
  const RhythmCopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ShadApp(
      title: 'Rhythm Cop',
      theme: rhythmComponentTheme,
      themeMode: ThemeMode.light,
      home: const HomePage(),
    );
  }
}
