import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// Serialize transitions so logout cannot be overtaken by a login resize.
abstract final class AccountWindow {
  static Future<void> _pending = Future.value();

  static const accountSize = Size(488, 480);

  static Future<void> showAccount() => _present(accountSize, false);

  static Future<void> showWorkspace(VoidCallback showContent) =>
      _present(const Size(1280, 720), true, showContent: showContent);

  static Future<void> _present(
    Size size,
    bool workspace, {
    VoidCallback? showContent,
  }) {
    _pending = _pending.then((_) async {
      try {
        await windowManager.hide();
        if (await windowManager.isMaximized()) await windowManager.unmaximize();
        await windowManager.setResizable(true);
        await windowManager.setMinimumSize(
          workspace ? const Size(720, 520) : const Size(380, 400),
        );
        await windowManager.setSize(size);
        await windowManager.center();
        await windowManager.setResizable(workspace);
        await windowManager.setMaximizable(workspace);
      } catch (error) {
        debugPrint('Could not resize the BeatPeck window: $error');
      }
      showContent?.call();
      // A hidden window may not produce a frame until it is shown.
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(milliseconds: 250),
        onTimeout: () {},
      );
      await reveal();
    });
    return _pending;
  }

  static Future<void> reveal() async {
    try {
      await windowManager.show();
    } catch (error) {
      debugPrint('Could not show the BeatPeck window: $error');
    }
  }
}
