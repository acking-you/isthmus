#include "tray_icon.h"

#include <shellapi.h>
#include <strsafe.h>
#include <windowsx.h>

#include "resource.h"

namespace {

constexpr UINT kIconId = 1;

// The icon and all its notifications share the same (HWND, ID) pair.
NOTIFYICONDATAW Icon(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  return data;
}

// A menu underlines the letter after an ampersand. Show a file's own.
std::wstring MenuText(const std::wstring& text) {
  std::wstring escaped;
  for (const wchar_t c : text) escaped.append(c == L'&' ? 2 : 1, c);
  return escaped;
}

}  // namespace

bool TrayIcon::Ensure(HWND window) const {
  auto data = Icon(window);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kCallback;
  data.hIcon = static_cast<HICON>(
      ::LoadImageW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_TRAY_ICON),
                   IMAGE_ICON, ::GetSystemMetrics(SM_CXSMICON),
                   ::GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  if (!data.hIcon) return false;
  const auto tip = transfer.empty() ? status : status + L"\n" + transfer;
  StringCchCopyW(data.szTip, ARRAYSIZE(data.szTip), tip.c_str());
  if (::Shell_NotifyIconW(NIM_MODIFY, &data)) return true;
  if (!::Shell_NotifyIconW(NIM_ADD, &data)) return false;

  // Version 4 also reports keyboard selection and the menu anchor.
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
  return true;
}

void TrayIcon::Remove(HWND window) const {
  auto data = Icon(window);
  ::Shell_NotifyIconW(NIM_DELETE, &data);
}

bool TrayIcon::Notify(HWND window, const std::wstring& title,
                      const std::wstring& body) const {
  auto data = Icon(window);
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_NONE | NIIF_RESPECT_QUIET_TIME;
  StringCchCopyW(data.szInfoTitle, ARRAYSIZE(data.szInfoTitle), title.c_str());
  StringCchCopyW(data.szInfo, ARRAYSIZE(data.szInfo), body.c_str());
  return ::Shell_NotifyIconW(NIM_MODIFY, &data) ||
         (Ensure(window) && ::Shell_NotifyIconW(NIM_MODIFY, &data));
}

TrayIcon::Action TrayIcon::OnEvent(HWND window, WPARAM wparam,
                                   LPARAM lparam) const {
  if (HIWORD(lparam) == kIconId) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case NIN_SELECT:
      case NIN_KEYSELECT:
      case NIN_BALLOONUSERCLICK:
        return Action::kOpen;
      case WM_CONTEXTMENU:
        return ShowMenu(window, {GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)});
    }
  } else if (!HIWORD(lparam) && wparam == kIconId) {
    // Explorer uses the legacy layout if NIM_SETVERSION failed.
    if (lparam == WM_LBUTTONUP || lparam == NIN_BALLOONUSERCLICK) {
      return Action::kOpen;
    }
    POINT cursor{};
    if (lparam == WM_RBUTTONUP && ::GetCursorPos(&cursor)) {
      return ShowMenu(window, cursor);
    }
  }
  return Action::kNone;
}

TrayIcon::Action TrayIcon::ShowMenu(HWND window, POINT anchor) const {
  if (open_label.empty()) return Action::kNone;
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return Action::kNone;

  ::AppendMenuW(menu, MF_STRING | MF_DISABLED, 0, status.c_str());
  if (!transfer.empty()) {
    ::AppendMenuW(menu, MF_STRING | MF_DISABLED, 0, MenuText(transfer).c_str());
  }
  if (!awake_label.empty()) {
    ::AppendMenuW(menu, MF_STRING | (awake ? MF_CHECKED : MF_UNCHECKED),
                  static_cast<UINT_PTR>(Action::kToggleAwake),
                  awake_label.c_str());
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, static_cast<UINT_PTR>(Action::kOpen),
                open_label.c_str());
  ::AppendMenuW(menu, MF_STRING, static_cast<UINT_PTR>(Action::kQuit),
                quit_label.c_str());

  // A hidden owner still needs foreground rights for outside clicks to
  // dismiss the popup. Return the command here, outside the modal loop.
  ::SetForegroundWindow(window);
  const int command = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
      anchor.x, anchor.y, 0, window, nullptr);
  ::DestroyMenu(menu);
  ::PostMessageW(window, WM_NULL, 0, 0);
  return static_cast<Action>(command);
}
