#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

#include <string>

// Explorer owns the displayed icon. Keep the state needed to replace it
// after a taskbar restart and to build a fresh menu for each invocation.
class TrayIcon {
 public:
  static constexpr UINT kCallback = WM_APP + 1;
  enum class Action { kNone, kOpen, kToggleAwake, kQuit };

  // The runner supplies the application HWND. Dart supplies localized text.
  std::wstring status = L"Isthmus";
  std::wstring transfer;
  std::wstring awake_label;
  bool awake = false;
  std::wstring open_label;
  std::wstring quit_label;

  bool Ensure(HWND window) const;
  void Remove(HWND window) const;
  bool Notify(HWND window, const std::wstring& title,
              const std::wstring& body) const;
  Action OnEvent(HWND window, WPARAM wparam, LPARAM lparam) const;

 private:
  Action ShowMenu(HWND window, POINT anchor) const;
};

#endif  // RUNNER_TRAY_ICON_H_
