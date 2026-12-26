#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "drop_corner.h"
#include "translator.h"
#include "tray_icon.h"
#include "win32_window.h"

// The main window outlives trips to the notification area.
class FlutterWindow : public Win32Window {
 public:
  static constexpr UINT kReopen = WM_APP + 2;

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
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  using Channel = flutter::MethodChannel<flutter::EncodableValue>;
  std::unique_ptr<Channel> window_channel_;
  std::unique_ptr<Channel> drop_channel_;
  std::unique_ptr<Channel> files_channel_;
  DropCorner drop_corner_;
  std::unique_ptr<Channel> notifier_channel_;
  TrayIcon tray_;
  std::unique_ptr<Translator> translator_;
  const UINT taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  void Open(bool user_requested);
  void HandleTrayEvent(WPARAM wparam, LPARAM lparam);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
