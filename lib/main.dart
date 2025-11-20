import 'package:flutter/material.dart';

import 'src/ui/home_page.dart';

void main() {
  runApp(const RhythmCopApp());
}

class RhythmCopApp extends StatelessWidget {
  const RhythmCopApp({super.key});

  @override
  Widget build(BuildContext context) {
    final Color seed = Colors.blueGrey;
    return MaterialApp(
      title: 'Rhythm Cop',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
        brightness: Brightness.light,
      ),
      home: const HomePage(),
    );
  }
}
