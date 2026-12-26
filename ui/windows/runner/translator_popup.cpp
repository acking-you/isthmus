#include "translator_popup.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>

#include "utils.h"

namespace {

using Value = flutter::EncodableValue;

constexpr wchar_t kClassName[] = L"ISTHMUS_TRANSLATOR_POPUP";
constexpr double kWidth = 460;
constexpr double kFirstHeight = 240;
// The space kept to the selection and to the screen's edges.
constexpr double kGap = 8;
// Enough room to grow in on the side it opens.
constexpr double kComfortable = 420;
// The room it always gets: over the selection when neither side of it has
// that much.
constexpr double kLeast = 260;

// Windows 11's rounded corners, for an SDK that does not name them.
constexpr DWORD kCornerPreference = 33;
constexpr DWORD kRound = 2;

double ScaleOf(HMONITOR monitor) {
  return FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
}

RECT WorkArea(HMONITOR monitor, LONG gap) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  ::GetMonitorInfoW(monitor, &info);
  RECT area = info.rcWork;
  ::InflateRect(&area, -gap, -gap);
  return area;
}

}  // namespace

TranslatorPopup::TranslatorPopup(const flutter::DartProject& project,
                                 std::function<void()> on_settings)
    : on_settings_(std::move(on_settings)) {
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WndProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  window_class.lpszClassName = kClassName;
  // Windows 10 has no rounded corners, which bring a shadow on 11.
  window_class.style = CS_DROPSHADOW;
  ::RegisterClassW(&window_class);

  const HMONITOR monitor = ::MonitorFromPoint({}, MONITOR_DEFAULTTOPRIMARY);
  const auto width = static_cast<LONG>(kWidth * ScaleOf(monitor));
  const auto height = static_cast<LONG>(kFirstHeight * ScaleOf(monitor));
  window_ = ::CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, kClassName,
                              L"Isthmus", WS_POPUP | WS_CLIPCHILDREN, 0, 0,
                              width, height, nullptr, nullptr,
                              window_class.hInstance, this);
  if (!window_) return;
  ::DwmSetWindowAttribute(window_, kCornerPreference, &kRound, sizeof(kRound));

  flutter::DartProject popup(project);
  popup.set_dart_entrypoint_arguments({"--translator-popup"});
  controller_ = std::make_unique<flutter::FlutterViewController>(width, height,
                                                                 popup);
  if (!controller_->engine() || !controller_->view()) {
    controller_ = nullptr;
    return;
  }
  const HWND view = controller_->view()->GetNativeWindow();
  ::SetParent(view, window_);
  ::MoveWindow(view, 0, 0, width, height, TRUE);

  channel_ = std::make_unique<Translator::Channel>(
      controller_->engine()->messenger(), "isthmus/translator_popup",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    OnCall(call, std::move(result));
  });
}

TranslatorPopup::~TranslatorPopup() {
  open_ = false;
  if (opened_) opened_->Success(Value(false));
  channel_ = nullptr;
  controller_ = nullptr;
  if (window_) ::DestroyWindow(window_);
}

void TranslatorPopup::Open(std::unique_ptr<Selection> selection,
                           const flutter::EncodableValue& context,
                           Translator::Result result) {
  if (opened_) opened_->Success(Value(false));
  opened_ = std::move(result);
  // Pressed again in the pinned popup, it still belongs to the app below.
  if (selection->window == window_) selection->window = selection_->window;
  selection_ = std::move(selection);
  if (!open_) pinned_ = false;
  moved_on_ = false;

  const auto program = Utf8FromUtf16(selection_->program.c_str());
  const auto dot = program.find_last_of('.');
  flutter::EncodableMap args{
      {Value("knownEmpty"), Value(selection_->known_empty)},
      {Value("secure"), Value(selection_->secure)},
      {Value("editable"), Value(selection_->editable)},
      {Value("trusted"), Value(true)},
      {Value("appId"), Value(program)},
      {Value("appName"), Value(program.substr(0, dot))},
      {Value("context"), context},
  };
  if (selection_->text) {
    args[Value("text")] = Value(Utf8FromUtf16(selection_->text->c_str()));
  }
  auto message = std::make_unique<Value>(std::move(args));
  if (ready_) {
    channel_->InvokeMethod("open", std::move(message));
  } else {
    pending_ = std::move(message);
  }
}

void TranslatorPopup::Close(bool notify) {
  if (!open_) return;
  open_ = false;
  pinned_ = false;
  if (opened_) opened_->Success(Value(false));
  opened_ = nullptr;
  const bool focused = ::GetForegroundWindow() == window_;
  // Focus goes back before the window hides. Windows would otherwise pick
  // the next window itself.
  if (focused && ::IsWindow(selection_->window)) {
    ::SetForegroundWindow(selection_->window);
  }
  ::ShowWindow(window_, SW_HIDE);
  if (notify) channel_->InvokeMethod("closed", nullptr);
}

void TranslatorPopup::OnCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    Translator::Result result) {
  const auto& name = call.method_name();
  if (name == "ready") {
    ready_ = true;
    if (pending_) channel_->InvokeMethod("open", std::move(pending_));
    result->Success();
  } else if (name == "show") {
    const auto* anchor = std::get_if<std::string>(call.arguments());
    result->Success(Value(Show(anchor ? *anchor : "screen")));
  } else if (name == "resize") {
    if (const auto* height = std::get_if<double>(call.arguments())) {
      Resize(*height);
    }
    result->Success();
  } else if (name == "close") {
    Close(false);
    result->Success();
  } else if (name == "pin") {
    pinned_ = call.arguments() && *call.arguments() == Value(true);
    result->Success();
  } else if (name == "drag") {
    result->Success();
    // The view holds the mouse since the press. Windows moves the window
    // from here until the button is let go of.
    ::ReleaseCapture();
    ::PostMessageW(window_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  } else if (name == "giveBack") {
    result->Success(Value(GiveBack()));
  } else if (name == "openSettings") {
    Close(true);
    on_settings_();
    result->Success();
  } else {
    result->NotImplemented();
  }
}

// Puts the window beside the selection, the pointer or in the middle of the
// screen, and answers how tall it may grow there, in logical pixels.
double TranslatorPopup::Show(const std::string& anchor) {
  const HWND front = ::GetForegroundWindow();
  if (selection_->window && front && front != window_ &&
      front != selection_->window) {
    moved_on_ = true;
    selection_->window = front;
  }
  if (!open_) {
    std::optional<RECT> beside;
    const POINT pointer = selection_->pointer;
    if (anchor == "selection" && selection_->bounds) {
      beside = selection_->bounds;
    } else if (anchor != "screen") {
      beside = RECT{pointer.x, pointer.y, pointer.x, pointer.y};
    }
    const HMONITOR monitor =
        beside ? ::MonitorFromRect(&*beside, MONITOR_DEFAULTTONEAREST)
               : ::MonitorFromPoint(pointer, MONITOR_DEFAULTTONEAREST);
    const double scale = ScaleOf(monitor);
    const auto gap = static_cast<LONG>(kGap * scale);
    const RECT area = WorkArea(monitor, gap);
    const auto width = static_cast<LONG>(kWidth * scale);
    const auto height = static_cast<LONG>(kFirstHeight * scale);
    LONG x = area.left + (area.right - area.left - width) / 2;
    LONG y = area.top + (area.bottom - area.top) / 5;
    grows_up_ = false;
    if (beside) {
      const LONG below = area.bottom - beside->bottom - gap;
      const LONG above = beside->top - gap - area.top;
      grows_up_ = below < static_cast<LONG>(kComfortable * scale) &&
                  above > below;
      x = beside->left;
      const auto least = static_cast<LONG>(kLeast * scale);
      y = grows_up_
              ? std::min(area.bottom,
                         std::max(beside->top - gap, area.top + least)) -
                    height
              : std::max(area.top,
                         std::min(beside->bottom + gap, area.bottom - least));
    }
    x = std::max(area.left, std::min(x, area.right - width));
    // Out of sight until the content has a size, which Resize reports.
    Cloak(true);
    placing_ = true;
    ::SetWindowPos(window_, HWND_TOPMOST, x, y, width, height,
                   SWP_NOACTIVATE);
    placing_ = false;
    height_ = kFirstHeight;
    open_ = true;
  }
  ::ShowWindow(window_, SW_SHOWNA);
  // Windows lets only the program that had the last input take the
  // keyboard. The shortcut was that, but its keys have been let go of
  // since, in the app in front. An empty input of our own counts again.
  INPUT nudge{};
  nudge.type = INPUT_MOUSE;
  ::SendInput(1, &nudge, sizeof(nudge));
  ::SetForegroundWindow(window_);
  const double scale = ScaleOf(
      ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST));
  return Room(Frame()) / scale;
}

// Follows the content's height, keeping the edge at the selection.
void TranslatorPopup::Resize(double height) {
  if (!open_) return;
  height_ = height;
  const RECT frame = Frame();
  const double scale = ScaleOf(
      ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST));
  const LONG physical = std::min(
      static_cast<LONG>(std::ceil(height * scale)), Room(frame));
  const LONG top = grows_up_ ? frame.bottom - physical : frame.top;
  if (physical != frame.bottom - frame.top) {
    ::SetWindowPos(window_, nullptr, frame.left, top, frame.right - frame.left,
                   physical, SWP_NOZORDER | SWP_NOACTIVATE);
  }
  if (cloaked_) Cloak(false);
  if (opened_) opened_->Success(Value(true));
  opened_ = nullptr;
}

LONG TranslatorPopup::Room(const RECT& frame) const {
  const HMONITOR monitor =
      ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  const double scale = ScaleOf(monitor);
  const RECT area = WorkArea(monitor, static_cast<LONG>(kGap * scale));
  const LONG room =
      grows_up_ ? frame.bottom - area.top : area.bottom - frame.top;
  // The user may have moved it to the very edge.
  return std::max(room, static_cast<LONG>(kLeast * scale));
}

// Hides and puts the app it came from in front again, for a paste.
bool TranslatorPopup::GiveBack() {
  const HWND source = selection_->window;
  Close(false);
  if (moved_on_ || !::IsWindow(source)) return false;
  ::SetForegroundWindow(source);
  // The switch is asynchronous. Keys sent before it land nowhere.
  for (int i = 0; i < 30 && ::GetForegroundWindow() != source; ++i) {
    ::Sleep(10);
  }
  return ::GetForegroundWindow() == source;
}

void TranslatorPopup::Cloak(bool cloaked) {
  const BOOL value = cloaked;
  ::DwmSetWindowAttribute(window_, DWMWA_CLOAK, &value, sizeof(value));
  cloaked_ = cloaked;
}

RECT TranslatorPopup::Frame() const {
  RECT frame{};
  ::GetWindowRect(window_, &frame);
  return frame;
}

LRESULT CALLBACK TranslatorPopup::WndProc(HWND window, UINT message,
                                          WPARAM wparam,
                                          LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    auto* popup = static_cast<TranslatorPopup*>(create->lpCreateParams);
    popup->window_ = window;
    ::SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(popup));
  } else if (auto* popup = reinterpret_cast<TranslatorPopup*>(
                 ::GetWindowLongPtrW(window, GWLP_USERDATA))) {
    return popup->Handle(message, wparam, lparam);
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

LRESULT TranslatorPopup::Handle(UINT message, WPARAM wparam,
                                LPARAM lparam) noexcept {
  const HWND window = window_;
  switch (message) {
    case WM_CLOSE:
      // Alt+F4 closes the popup. The main window has its own.
      Close(true);
      return 0;
    case WM_ACTIVATE:
      if (LOWORD(wparam) == WA_INACTIVE) {
        if (open_ && !pinned_) Close(true);
      } else if (controller_ && controller_->view()) {
        ::SetFocus(controller_->view()->GetNativeWindow());
      }
      return 0;
    case WM_SIZE:
      if (controller_ && controller_->view()) {
        ::MoveWindow(controller_->view()->GetNativeWindow(), 0, 0,
                     LOWORD(lparam), HIWORD(lparam), TRUE);
      }
      return 0;
    case WM_DPICHANGED: {
      if (placing_) return 0;
      // Dragged to another screen.
      const auto* next = reinterpret_cast<const RECT*>(lparam);
      const double scale = HIWORD(wparam) / 96.0;
      ::SetWindowPos(window, nullptr, next->left, next->top,
                     static_cast<int>(kWidth * scale),
                     static_cast<int>(std::ceil(height_ * scale)),
                     SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_NCDESTROY:
      ::SetWindowLongPtrW(window, GWLP_USERDATA, 0);
      window_ = nullptr;
      break;
    default:
      break;
  }
  if (controller_) {
    if (const auto result = controller_->HandleTopLevelWindowProc(
            window, message, wparam, lparam)) {
      return *result;
    }
    if (message == WM_FONTCHANGE) controller_->engine()->ReloadSystemFonts();
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}
