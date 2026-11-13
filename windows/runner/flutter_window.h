#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  bool ShowSimulatedInputWindow();
  static LRESULT CALLBACK SimulatedInputWindowProc(HWND window, UINT message,
                                                   WPARAM wparam, LPARAM lparam);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      simulated_input_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      score_drop_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      app_updates_channel_;
  HWND simulated_input_window_ = nullptr;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
