#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

std::wstring Utf16(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int length = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                     static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), length);
  return wide;
}

std::wstring StringArgument(const flutter::EncodableMap& args,
                            const char* key) {
  auto found = args.find(flutter::EncodableValue(key));
  if (found == args.end()) return {};
  const auto* value = std::get_if<std::string>(&found->second);
  return value ? Utf16(*value) : std::wstring();
}

// A window can outlive the display that used to contain it. Preserve every
// placement still on a monitor, including negative coordinates.
void RecoverOffscreenWindow(HWND window) {
  if (::MonitorFromWindow(window, MONITOR_DEFAULTTONULL)) return;
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  RECT bounds{};
  const auto nearest = ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  if (!::GetMonitorInfoW(nearest, &info) || !::GetWindowRect(window, &bounds)) {
    return;
  }
  const RECT& work = info.rcWork;
  const LONG dx = (work.right - work.left) - (bounds.right - bounds.left);
  const LONG dy = (work.bottom - work.top) - (bounds.bottom - bounds.top);
  ::SetWindowPos(window, nullptr, work.left + std::max(0L, dx / 2),
                 work.top + std::max(0L, dy / 2), 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

}  // namespace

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

  auto* messenger = flutter_controller_->engine()->messenger();
  const auto* codec = &flutter::StandardMethodCodec::GetInstance();
  window_channel_ =
      std::make_unique<Channel>(messenger, "isthmus/window", codec);
  window_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "show") {
      Open(call.arguments() &&
           *call.arguments() == flutter::EncodableValue(true));
      result->Success();
    } else if (call.method_name() == "setTrayMenu") {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      if (!args) {
        result->Error("bad-arguments", "setTrayMenu takes a map");
        return;
      }
      tray_.status = StringArgument(*args, "status");
      tray_.awake_label = StringArgument(*args, "awakeLabel");
      tray_.open_label = StringArgument(*args, "openLabel");
      tray_.quit_label = StringArgument(*args, "quitLabel");
      const auto awake = args->find(flutter::EncodableValue("awake"));
      tray_.awake = awake != args->end() &&
                    awake->second == flutter::EncodableValue(true);
      tray_.Ensure(GetHandle());
      result->Success();
    } else {
      result->NotImplemented();
    }
  });

  drop_channel_ =
      std::make_unique<Channel>(messenger, "isthmus/drop_corner", codec);
  drop_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "configure") {
      result->NotImplemented();
      return;
    }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) {
      drop_corner_.Disable();
      result->Success();
      return;
    }
    const auto* target = drop_corner_.Enable(
        StringArgument(*args, "title"), StringArgument(*args, "caption"),
        [this](const std::vector<std::wstring>& paths) {
          flutter::EncodableList files;
          for (const auto& path : paths) {
            auto utf8 = Utf8FromUtf16(path.c_str());
            if (!utf8.empty()) files.emplace_back(std::move(utf8));
          }
          if (files.empty()) return;
          drop_channel_->InvokeMethod(
              "drop",
              std::make_unique<flutter::EncodableValue>(std::move(files)));
        });
    if (!target) {
      result->Error("drop-corner", "Could not register the drop target");
      return;
    }
    result->Success();
  });

  // Keep notifications on the platform thread. Calling Flutter from a
  // WinRT toast thread used to freeze the app when a banner disappeared.
  notifier_channel_ =
      std::make_unique<Channel>(messenger, "isthmus/notifier", codec);
  notifier_channel_->SetMethodCallHandler([this](const auto& call,
                                                 auto result) {
    if (call.method_name() != "notify") {
      result->NotImplemented();
      return;
    }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) {
      result->Error("bad-arguments", "notify takes a map");
      return;
    }
    const bool shown = tray_.Notify(GetHandle(), StringArgument(*args, "title"),
                                    StringArgument(*args, "body"));
    result->Success(flutter::EncodableValue(shown));
  });

  flutter_controller_->engine()->SetNextFrameCallback([this]() { Show(); });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

// Restore a minimized window without losing a maximized window's placement.
void FlutterWindow::Open(bool user_requested) {
  HWND window = GetHandle();
  // A second launch or icon activation can arrive inside TrackPopupMenu.
  // Stop tracking before restoring the window, even for an inactive owner.
  if (user_requested) ::EndMenu();
  if (!::IsWindowVisible(window) || ::IsIconic(window)) {
    ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  }
  RecoverOffscreenWindow(window);
  if (::GetForegroundWindow() == window) return;
  if (!::SetForegroundWindow(window) && user_requested) {
    // Windows can deny keyboard focus (e.g. an accessibility invocation
    // through Explorer). Surface the requested window at the top of the
    // ordinary stack, leaving focus and the user's topmost windows alone.
    constexpr UINT flags =
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
    ::SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, flags);
    ::SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0, flags);
  }
}

void FlutterWindow::HandleTrayEvent(WPARAM wparam, LPARAM lparam) {
  switch (tray_.OnEvent(GetHandle(), wparam, lparam)) {
    case TrayIcon::Action::kOpen:
      Open(true);
      break;
    case TrayIcon::Action::kToggleAwake:
      window_channel_->InvokeMethod("toggleAwake", nullptr);
      break;
    case TrayIcon::Action::kQuit:
      window_channel_->InvokeMethod("quit", nullptr);
      break;
    case TrayIcon::Action::kNone:
      break;
  }
}

void FlutterWindow::OnDestroy() {
  drop_corner_.Disable();
  drop_channel_ = nullptr;
  window_channel_ = nullptr;
  notifier_channel_ = nullptr;
  flutter_controller_ = nullptr;
  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // A close must never reach Flutter's exit negotiation. Finish hiding
  // synchronously so a following click cannot race a pending Dart hide.
  if (message == WM_CLOSE) {
    ::ShowWindow(hwnd, tray_.Ensure(hwnd) ? SW_HIDE : SW_MINIMIZE);
    return 0;
  }
  if (message == kReopen) {
    Open(true);
    return 0;
  }
  if (message == TrayIcon::kCallback && window_channel_) {
    HandleTrayEvent(wparam, lparam);
    return 0;
  }
  if (message == WM_DESTROY) {
    tray_.Remove(hwnd);
  } else if ((taskbar_created_ && message == taskbar_created_) ||
             (message == WM_POWERBROADCAST &&
              (wparam == PBT_APMRESUMEAUTOMATIC ||
               wparam == PBT_APMRESUMESUSPEND))) {
    if (!tray_.Ensure(hwnd) && !::IsWindowVisible(hwnd)) {
      ::ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
    }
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

  if (message == WM_FONTCHANGE && flutter_controller_) {
    flutter_controller_->engine()->ReloadSystemFonts();
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
