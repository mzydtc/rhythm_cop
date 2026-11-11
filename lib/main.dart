import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'src/ui/home_page.dart';
import 'src/ui/rhythm_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var customWindowFrame = false;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setTitle('Rhythm Cop');
      await windowManager.setMinimumSize(const Size(720, 520));
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      customWindowFrame = true;
    } catch (error) {
      debugPrint('Could not configure the Rhythm Cop window: $error');
    }
  }
  runApp(RhythmCopApp(customWindowFrame: customWindowFrame));
}

class RhythmCopApp extends StatelessWidget {
  const RhythmCopApp({super.key, this.customWindowFrame = false});

  final bool customWindowFrame;

  @override
  Widget build(BuildContext context) {
    return ShadApp(
      title: 'Rhythm Cop',
      theme: rhythmComponentTheme,
      themeMode: ThemeMode.light,
      materialThemeBuilder: rhythmMaterialTheme,
      home: HomePage(customWindowFrame: customWindowFrame),
    );
  }
}
