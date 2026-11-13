#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  score_drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "beatpeck/score_drop",
          &flutter::StandardMethodCodec::GetInstance());
  DragAcceptFiles(GetHandle(), TRUE);

  app_updates_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "beatpeck/app_updates",
          &flutter::StandardMethodCodec::GetInstance());
  app_updates_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "currentVersion") {
          result->Success(flutter::EncodableValue(FLUTTER_VERSION));
        } else if (call.method_name() == "openDownload") {
          const auto* url = call.arguments()
                                ? std::get_if<std::string>(call.arguments())
                                : nullptr;
          if (!url || url->rfind("https://", 0) != 0) {
            result->Error("invalid_download_url");
            return;
          }
          // The Dart client constructs an ASCII URL for the release asset.
          const auto handle = ShellExecuteA(GetHandle(), "open", url->c_str(),
                                            nullptr, nullptr, SW_SHOWNORMAL);
          result->Success(flutter::EncodableValue(
              reinterpret_cast<INT_PTR>(handle) > 32));
        } else {
          result->NotImplemented();
        }
      });

  simulated_input_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "beatpeck/simulated_input_window",
          &flutter::StandardMethodCodec::GetInstance());
  simulated_input_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() != "show") {
          result->NotImplemented();
          return;
        }
        const auto* show = call.arguments() ? std::get_if<bool>(call.arguments())
                                            : nullptr;
        if (!show) {
          result->Error("invalid_argument");
        } else if (*show && !ShowSimulatedInputWindow()) {
          result->Error("window_creation_failed");
        } else {
          if (!*show && simulated_input_window_) {
            DestroyWindow(simulated_input_window_);
          }
          result->Success();
        }
      });

  // Dart shows the window after it resolves the saved session and sets its size.
  return true;
}

void FlutterWindow::OnDestroy() {
  DragAcceptFiles(GetHandle(), FALSE);
  score_drop_channel_.reset();
  if (app_updates_channel_) {
    app_updates_channel_->SetMethodCallHandler(nullptr);
    app_updates_channel_.reset();
  }
  if (simulated_input_window_) {
    DestroyWindow(simulated_input_window_);
  }
  if (simulated_input_channel_) {
    simulated_input_channel_->SetMethodCallHandler(nullptr);
    simulated_input_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

bool FlutterWindow::ShowSimulatedInputWindow() {
  if (simulated_input_window_) {
    return true;
  }
  const HINSTANCE instance = GetModuleHandle(nullptr);
  static constexpr wchar_t kWindowClass[] = L"BeatPeckSimulatedInput";
  static const ATOM registered_class = [&]() {
    WNDCLASSW window_class = {};
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.lpfnWndProc = SimulatedInputWindowProc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursor(nullptr, IDC_HAND);
    window_class.hbrBackground = GetSysColorBrush(COLOR_WINDOW);
    window_class.lpszClassName = kWindowClass;
    return RegisterClassW(&window_class);
  }();
  if (!registered_class) {
    return false;
  }

  const HWND owner = GetHandle();
  RECT bounds = {};
  GetWindowRect(owner, &bounds);
  const int dpi = static_cast<int>(GetDpiForWindow(owner));
  const int width = MulDiv(320, dpi, 96);
  const int height = MulDiv(150, dpi, 96);
  simulated_input_window_ = CreateWindowExW(
      WS_EX_TOOLWINDOW, kWindowClass, L"\u6A21\u62DF\u6572\u51FB",
      WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME, bounds.right - width,
      bounds.top + MulDiv(48, dpi, 96), width, height, owner, nullptr, instance,
      this);
  if (!simulated_input_window_) {
    return false;
  }
  ShowWindow(simulated_input_window_, SW_SHOWNOACTIVATE);
  return true;
}

LRESULT CALLBACK FlutterWindow::SimulatedInputWindowProc(HWND window,
                                                        UINT message,
                                                        WPARAM wparam,
                                                        LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* creation = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(creation->lpCreateParams));
  }
  auto* self = reinterpret_cast<FlutterWindow*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  switch (message) {
    case WM_GETMINMAXINFO: {
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      const auto dpi = GetDpiForWindow(window);
      limits->ptMinTrackSize.x = MulDiv(180, dpi, 96);
      limits->ptMinTrackSize.y = MulDiv(90, dpi, 96);
      return 0;
    }
    case WM_DPICHANGED: {
      const auto* bounds = reinterpret_cast<const RECT*>(lparam);
      SetWindowPos(window, nullptr, bounds->left, bounds->top,
                   bounds->right - bounds->left, bounds->bottom - bounds->top,
                   SWP_NOACTIVATE | SWP_NOZORDER);
      return 0;
    }
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK:
      if (self && self->simulated_input_channel_) {
        self->simulated_input_channel_->InvokeMethod("hit", nullptr);
      }
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT paint;
      HDC context = BeginPaint(window, &paint);
      RECT bounds;
      GetClientRect(window, &bounds);
      const auto previous_font =
          SelectObject(context, GetStockObject(DEFAULT_GUI_FONT));
      SetTextColor(context, GetSysColor(COLOR_WINDOWTEXT));
      SetBkMode(context, TRANSPARENT);
      DrawTextW(context, L"\u70B9\u51FB\u6B64\u7A97\u53E3\u6A21\u62DF\u97F3\u5934",
                -1, &bounds, DT_SINGLELINE | DT_CENTER | DT_VCENTER);
      SelectObject(context, previous_font);
      EndPaint(window, &paint);
      return 0;
    }
    case WM_NCDESTROY:
      if (self && self->simulated_input_window_ == window) {
        self->simulated_input_window_ = nullptr;
      }
      break;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_DROPFILES) {
    const auto drop = reinterpret_cast<HDROP>(wparam);
    POINT point{};
    const bool client_drop = DragQueryPoint(drop, &point);
    const UINT length = DragQueryFileW(drop, 0, nullptr, 0);
    std::wstring path(length + 1, L'\0');
    if (client_drop && length && score_drop_channel_ &&
        DragQueryFileW(drop, 0, path.data(), length + 1)) {
      const auto utf8_path = Utf8FromUtf16(path.c_str());
      score_drop_channel_->InvokeMethod(
          "drop", std::make_unique<flutter::EncodableValue>(
                      flutter::EncodableList{flutter::EncodableValue(utf8_path),
                                             flutter::EncodableValue(static_cast<int>(point.x)),
                                             flutter::EncodableValue(static_cast<int>(point.y))}));
    }
    DragFinish(drop);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
