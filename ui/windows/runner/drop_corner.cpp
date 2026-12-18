#include "drop_corner.h"

#include <windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <shellscalingapi.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstdlib>
#include <optional>
#include <utility>

using Microsoft::WRL::ComPtr;

namespace {
constexpr wchar_t kClassName[] = L"IsthmusDropCorner";
constexpr UINT_PTR kTimer = 1;

bool PrimaryButtonDown() {
  const int button =
      ::GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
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

// The Dart painter sends two 2x PNGs per locale. Keep premultiplied pixels
// for UpdateLayeredWindow, resampling only when the display's DPI changes.
class CornerBitmap {
 public:
  CornerBitmap() = default;
  CornerBitmap(const CornerBitmap&) = delete;
  CornerBitmap& operator=(const CornerBitmap&) = delete;
  ~CornerBitmap() {
    if (bitmap_) ::DeleteObject(bitmap_);
  }

  bool Load(IWICImagingFactory* factory, const std::vector<uint8_t>& png) {
    if (png.empty() || png.size() > 2 * 1024 * 1024) return false;
    ComPtr<IStream> stream;
    stream.Attach(
        ::SHCreateMemStream(png.data(), static_cast<UINT>(png.size())));
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICBitmapSource> pixels;
    if (!stream ||
        FAILED(factory->CreateDecoderFromStream(
            stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder)) ||
        FAILED(decoder->GetFrame(0, &frame)) ||
        FAILED(frame->GetSize(&width_, &height_)) || !width_ || !height_ ||
        width_ > 1024 || height_ > 1024 ||
        FAILED(::WICConvertBitmapSource(GUID_WICPixelFormat32bppPBGRA,
                                        frame.Get(), &pixels)) ||
        FAILED(factory->CreateBitmapFromSource(
            pixels.Get(), WICBitmapCacheOnLoad, &source_))) {
      return false;
    }
    return true;
  }

  bool Fit(IWICImagingFactory* factory, int dpi) {
    if (bitmap_ && dpi_ == dpi) return true;
    const int width = ::MulDiv(static_cast<int>(width_), dpi, 192);
    const int height = ::MulDiv(static_cast<int>(height_), dpi, 192);
    if (width <= 0 || height <= 0 || width > 4096 || height > 4096)
      return false;
    ComPtr<IWICBitmapScaler> scaler;
    if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
        FAILED(scaler->Initialize(source_.Get(), width, height,
                                  WICBitmapInterpolationModeFant))) {
      return false;
    }
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    HBITMAP bitmap =
        ::CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bitmap) return false;
    auto* bytes = static_cast<BYTE*>(bits);
    const UINT size = width * height * 4;
    if (FAILED(scaler->CopyPixels(nullptr, width * 4, size, bytes))) {
      ::DeleteObject(bitmap);
      return false;
    }
    // Alpha zero passes OLE hit testing through, including at the screen
    // edge. The 1/255 margin keeps the extreme top-right pixel droppable.
    for (UINT i = 3; i < size; i += 4) {
      if (!bytes[i]) bytes[i] = 1;
    }
    if (bitmap_) ::DeleteObject(bitmap_);
    bitmap_ = bitmap;
    size_ = {width, height};
    dpi_ = dpi;
    return true;
  }

  bool Show(HWND window, const RECT& screen) const {
    HDC dc = ::CreateCompatibleDC(nullptr);
    if (!dc) return false;
    const auto old = ::SelectObject(dc, bitmap_);
    POINT dest{screen.right - size_.cx, screen.top};
    SIZE size = size_;
    POINT source{};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    const BOOL ok = ::UpdateLayeredWindow(window, nullptr, &dest, &size, dc,
                                          &source, 0, &blend, ULW_ALPHA);
    ::SelectObject(dc, old);
    ::DeleteDC(dc);
    return ok != FALSE;
  }

 private:
  ComPtr<IWICBitmap> source_;
  HBITMAP bitmap_ = nullptr;
  SIZE size_{};
  UINT width_ = 0;
  UINT height_ = 0;
  int dpi_ = 0;
};
}  // namespace

class DropCorner::Target final : public IDropTarget {
 public:
  explicit Target(OnDrop on_drop) : on_drop_(std::move(on_drop)) {}

  bool Start(const std::vector<uint8_t>& hint,
             const std::vector<uint8_t>& panel) {
    if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory_))) ||
        !hint_.Load(factory_.Get(), hint) ||
        !panel_.Load(factory_.Get(), panel) || !hint_.Fit(factory_.Get(), 96) ||
        !panel_.Fit(factory_.Get(), 96)) {
      return false;
    }
    WNDCLASSW wc{};
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.lpfnWndProc = WindowProc;
    wc.lpszClassName = kClassName;
    if (!::RegisterClassW(&wc) &&
        ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      return false;
    }
    const DWORD style =
        WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
    window_ = ::CreateWindowExW(style, kClassName, L"", WS_POPUP, 0, 0, 0, 0,
                                nullptr, nullptr, wc.hInstance, nullptr);
    if (!window_) return false;
    ::SetWindowLongPtrW(window_, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(this));
    if (FAILED(::RegisterDragDrop(window_, this))) {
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
    *effect =
        files_ && on_drop_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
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
    GUITHREADINFO gui{};
    gui.cbSize = sizeof(gui);
    if (::GetGUIThreadInfo(0, &gui) &&
        (gui.flags & (GUI_INMOVESIZE | GUI_INMENUMODE))) {
      return Hide();
    }
    const auto monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTONULL);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!monitor || !::GetMonitorInfoW(monitor, &info)) return Hide();
    UINT x = 96, y = 96;
    if (FAILED(::GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y))) x = 96;
    const int dpi = static_cast<int>(x);
    const bool moved = dpi != dpi_ || !::EqualRect(&screen_, &info.rcMonitor);
    dpi_ = dpi;
    screen_ = info.rcMonitor;
    // OLE advertises the data type only on entry. Offer the small target
    // on approach, then expand in place only for a real file copy.
    if (point.x < screen_.right - Scale(540) ||
        point.y > screen_.top + Scale(highlighted_ ? 360 : 230)) {
      return Hide();
    }
    if (moved || !::IsWindowVisible(window_)) Present();
  }

  void Present() {
    CornerBitmap& image = highlighted_ ? panel_ : hint_;
    if (!image.Fit(factory_.Get(), dpi_) || !image.Show(window_, screen_)) {
      return Hide();
    }
    ::SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  }

  void Hide() {
    files_ = false;
    highlighted_ = false;
    if (window_ && ::IsWindowVisible(window_)) ::ShowWindow(window_, SW_HIDE);
  }

  void Highlight(bool show) {
    if (!window_ || highlighted_ == show) return;
    highlighted_ = show;
    if (::IsWindowVisible(window_)) Present();
  }

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
    auto* self =
        reinterpret_cast<Target*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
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
  RECT screen_{};
  ComPtr<IWICImagingFactory> factory_;
  CornerBitmap hint_;
  CornerBitmap panel_;
  OnDrop on_drop_;
};

DropCorner::~DropCorner() { Disable(); }

IDropTarget* DropCorner::Enable(const std::vector<uint8_t>& hint,
                                const std::vector<uint8_t>& panel,
                                OnDrop on_drop) {
  Disable();
  target_ = new Target(std::move(on_drop));
  if (target_->Start(hint, panel)) return target_;
  Disable();
  return nullptr;
}

void DropCorner::Disable() {
  if (!target_) return;
  target_->Stop();
  target_->Release();
  target_ = nullptr;
}
