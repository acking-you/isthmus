#include "drop_corner.h"

#include <windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <shellscalingapi.h>

#include <cstdlib>
#include <optional>
#include <utility>

#include "resource.h"

namespace {
constexpr wchar_t kClassName[] = L"IsthmusDropCorner";
constexpr UINT_PTR kTimer = 1;

bool PrimaryButtonDown() {
  const int button = ::GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  return (::GetAsyncKeyState(button) & 0x8000) != 0;
}

FORMATETC FileFormat() {
  return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

// QueryGetData suffices during hover. Only ask the source for actual paths
// once the user lets go. The source owns the originals, including folders.
std::vector<std::wstring> FilePaths(IDataObject* data) {
  auto format = FileFormat();
  STGMEDIUM medium{};
  if (FAILED(data->GetData(&format, &medium))) return {};
  std::vector<std::wstring> paths;
  if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal) {
    const auto drop = reinterpret_cast<HDROP>(medium.hGlobal);
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; ++i) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      if (length == 0 || length >= UNICODE_STRING_MAX_CHARS) continue;
      std::wstring path(length + 1, L'\0');
      if (::DragQueryFileW(drop, i, path.data(), length + 1) == length) {
        path.resize(length);
        paths.push_back(std::move(path));
      }
    }
  }
  ::ReleaseStgMedium(&medium);
  return paths;
}
}  // namespace

class DropCorner::Target final : public IDropTarget {
 public:
  Target(std::wstring title, std::wstring caption, OnDrop on_drop)
      : title_(std::move(title)),
        caption_(std::move(caption)),
        on_drop_(std::move(on_drop)) {}

  bool Start() {
    WNDCLASSW wc{};
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.lpfnWndProc = WindowProc;
    wc.lpszClassName = kClassName;
    if (!::RegisterClassW(&wc) &&
        ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      return false;
    }
    const DWORD style = WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW |
                        WS_EX_TOPMOST;
    window_ = ::CreateWindowExW(style, kClassName, L"", WS_POPUP, 0, 0, 0, 0,
                                nullptr, nullptr, wc.hInstance, nullptr);
    if (!window_) return false;
    ::SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    // Alpha zero would make the window invisible to OLE hit testing too.
    if (!::SetLayeredWindowAttributes(window_, 0, 1, LWA_ALPHA) ||
        FAILED(::RegisterDragDrop(window_, this))) {
      return false;
    }
    registered_ = true;
    return ::SetTimer(window_, kTimer, 75, nullptr) != 0;
  }

  void Stop() {
    // The source can hold an OLE reference past a language change or quit.
    on_drop_ = nullptr;
    if (!window_) return;
    ::KillTimer(window_, kTimer);
    if (registered_) ::RevokeDragDrop(window_);
    ::DestroyWindow(window_);
    window_ = nullptr;
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (iid != IID_IUnknown && iid != IID_IDropTarget) return E_NOINTERFACE;
    *out = static_cast<IDropTarget*>(this);
    AddRef();
    return S_OK;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return ::InterlockedIncrement(&references_);
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG remaining = ::InterlockedDecrement(&references_);
    if (!remaining) delete this;
    return remaining;
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL,
                                      DWORD* effect) override {
    auto format = FileFormat();
    files_ = data && data->QueryGetData(&format) == S_OK;
    // Get out of the way of an unrelated drag for the rest of this press.
    rejected_ = !files_;
    return DragOver(0, {}, effect);
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    if (!effect) return E_POINTER;
    *effect = files_ && on_drop_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
    Highlight(*effect == DROPEFFECT_COPY);
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    files_ = false;
    Highlight(false);
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL,
                                 DWORD* effect) override {
    if (!effect) return E_POINTER;
    const bool copy = files_ && (*effect & DROPEFFECT_COPY) != 0;
    *effect = DROPEFFECT_NONE;
    Hide();
    if (!copy || !on_drop_ || !data) return S_OK;
    const auto paths = FilePaths(data);
    if (!paths.empty() && on_drop_) {
      *effect = DROPEFFECT_COPY;
      on_drop_(paths);
    }
    return S_OK;
  }

 private:
  int Scale(int pixels) const { return ::MulDiv(pixels, dpi_, 96); }

  void FollowDrag() {
    if (!PrimaryButtonDown()) {
      press_.reset();
      moving_ = false;
      rejected_ = false;
      // OLE may still be delivering Drop for this button release.
      if (highlighted_ && release_ticks_++ < 2) return;
      Hide();
      return;
    }
    release_ticks_ = 0;
    if (rejected_) return Hide();
    POINT point{};
    if (!::GetCursorPos(&point)) return Hide();
    // The corner often contains another app's caption buttons. A click or
    // stationary press must not put a hit-testable window over them.
    if (!press_) press_ = point;
    if (!moving_) {
      if (std::abs(point.x - press_->x) < ::GetSystemMetrics(SM_CXDRAG) &&
          std::abs(point.y - press_->y) < ::GetSystemMetrics(SM_CYDRAG)) {
        return;
      }
      moving_ = true;
    }
    const auto monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTONULL);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!monitor || !::GetMonitorInfoW(monitor, &info)) return Hide();
    UINT x = 96, y = 96;
    if (FAILED(::GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y))) x = 96;
    dpi_ = static_cast<int>(x);
    const auto& screen = info.rcMonitor;
    // Arm just before entry. Only OLE can make the card visible.
    if (point.x < screen.right - Scale(420) ||
        point.y > screen.top + Scale(190)) {
      return Hide();
    }
    const int width = Scale(280), height = Scale(84);
    const int left = screen.right - width;
    RECT bounds{};
    if (::IsWindowVisible(window_) && ::GetWindowRect(window_, &bounds) &&
        bounds.left == left && bounds.top == screen.top &&
        bounds.right == screen.right && bounds.bottom == screen.top + height) {
      return;
    }
    ::SetWindowPos(window_, HWND_TOPMOST, left, screen.top, width, height,
                   SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }

  void Hide() {
    DragLeave();
    if (window_ && ::IsWindowVisible(window_)) ::ShowWindow(window_, SW_HIDE);
  }

  void Highlight(bool show) {
    if (!window_ || highlighted_ == show) return;
    highlighted_ = show;
    if (show) {
      ::RedrawWindow(window_, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW);
    }
    ::SetLayeredWindowAttributes(window_, 0, show ? 250 : 1, LWA_ALPHA);
  }

  void Paint() const {
    PAINTSTRUCT paint{};
    HDC dc = ::BeginPaint(window_, &paint);
    RECT area{};
    ::GetClientRect(window_, &area);
    ::SetDCBrushColor(dc, RGB(20, 33, 54));
    const auto brush = static_cast<HBRUSH>(::GetStockObject(DC_BRUSH));
    ::FillRect(dc, &area, brush);
    ::SetDCBrushColor(dc, RGB(66, 154, 255));
    area.top = area.bottom - Scale(3);
    ::FillRect(dc, &area, brush);
    const int icon_size = Scale(40);
    auto icon = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        icon_size, icon_size, LR_SHARED));
    ::DrawIconEx(dc, Scale(18), Scale(22), icon, icon_size, icon_size, 0,
                 nullptr, DI_NORMAL);
    ::SetBkMode(dc, TRANSPARENT);
    auto line = [&](const std::wstring& text, int top, int size, int weight,
                    COLORREF color) {
      RECT rect{Scale(72), Scale(top), area.right - Scale(10), Scale(top + 24)};
      HFONT font = ::CreateFontW(-Scale(size), 0, 0, 0, weight, FALSE, FALSE,
                                 FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                                 CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                 DEFAULT_PITCH, L"Segoe UI");
      auto previous = ::SelectObject(dc, font);
      ::SetTextColor(dc, color);
      ::DrawTextW(dc, text.c_str(), -1, &rect,
                  DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
      ::SelectObject(dc, previous);
      ::DeleteObject(font);
    };
    line(caption_, 17, 13, FW_MEDIUM, RGB(166, 209, 255));
    line(title_, 40, 15, FW_SEMIBOLD, RGB(255, 255, 255));
    ::EndPaint(window_, &paint);
  }

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
    auto* self = reinterpret_cast<Target*>(
        ::GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self) {
      switch (message) {
        case WM_TIMER:
          self->FollowDrag();
          return 0;
        case WM_MOUSEACTIVATE:
          return MA_NOACTIVATE;
        case WM_NCHITTEST:
          if (!self->highlighted_ && !PrimaryButtonDown()) return HTTRANSPARENT;
          break;
        case WM_DISPLAYCHANGE:
        case WM_CLOSE:
          self->Hide();
          return 0;
        case WM_PAINT:
          self->Paint();
          return 0;
      }
    }
    return ::DefWindowProcW(window, message, wparam, lparam);
  }

  LONG references_ = 1;
  HWND window_ = nullptr;
  bool registered_ = false;
  bool files_ = false;
  std::optional<POINT> press_;
  bool moving_ = false;
  bool rejected_ = false;
  bool highlighted_ = false;
  int release_ticks_ = 0;
  int dpi_ = 96;
  const std::wstring title_;
  const std::wstring caption_;
  OnDrop on_drop_;
};

DropCorner::~DropCorner() { Disable(); }

IDropTarget* DropCorner::Enable(std::wstring title, std::wstring caption,
                               OnDrop on_drop) {
  Disable();
  target_ = new Target(std::move(title), std::move(caption), std::move(on_drop));
  if (target_->Start()) return target_;
  Disable();
  return nullptr;
}

void DropCorner::Disable() {
  if (!target_) return;
  target_->Stop();
  target_->Release();
  target_ = nullptr;
}
