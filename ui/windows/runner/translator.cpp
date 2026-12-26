#include "translator.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <thread>

#include "translator_popup.h"
#include "translator_selection.h"

namespace {

using Value = flutter::EncodableValue;

constexpr wchar_t kClassName[] = L"ISTHMUS_TRANSLATOR";
constexpr int kHotKey = 1;
constexpr UINT_PTR kTimer = 1;
constexpr UINT_PTR kLayoutTimer = 2;
// Carries the press's generation and a `Selection*` to take over.
constexpr UINT kSelection = WM_APP + 1;
// How long the popup waits for the app in front to describe its selection.
constexpr UINT kPatience = 600;
// Windows hands the keyboard layout on to an app shortly after it comes to
// the front.
constexpr UINT kLayoutDelay = 250;

bool Flag(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(Value(name));
  return found != args.end() && found->second == Value(true);
}

std::wstring Lower(std::wstring text) {
  ::CharLowerBuffW(text.data(), static_cast<DWORD>(text.size()));
  return text;
}

std::wstring Utf16(const std::string& utf8) {
  const int size = static_cast<int>(utf8.size());
  std::wstring wide(size, L'\0');
  wide.resize(size ? ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), size,
                                           wide.data(), size)
                   : 0);
  return wide;
}

// The virtual key at a place of the keyboard, in the layout of `thread`. A
// console tells no layout, so this thread's own stands in for it.
UINT KeyAt(UINT scan_code, DWORD thread) {
  const HKL layout = ::GetKeyboardLayout(thread);
  const UINT key =
      layout ? ::MapVirtualKeyExW(scan_code, MAPVK_VSC_TO_VK, layout) : 0;
  return key ? key : ::MapVirtualKeyW(scan_code, MAPVK_VSC_TO_VK);
}

bool IsDown(UINT key) { return ::GetAsyncKeyState(key) < 0; }

}  // namespace

Translator* Translator::instance_ = nullptr;

Translator::Translator(const flutter::DartProject& project,
                       flutter::BinaryMessenger* messenger)
    : project_(project) {
  instance_ = this;
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WndProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.lpszClassName = kClassName;
  ::RegisterClassW(&window_class);
  window_ = ::CreateWindowExW(0, kClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                              nullptr, window_class.hInstance, nullptr);
  ::SetWindowLongPtrW(window_, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(this));

  channel_ = std::make_unique<Channel>(
      messenger, "isthmus/translator",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "configure") {
      result->Success(Value(
          Configure(std::get_if<flutter::EncodableMap>(call.arguments()))));
    } else if (call.method_name() == "pause") {
      paused_ = call.arguments() && *call.arguments() == Value(true);
      result->Success(Value(Register()));
    } else if (call.method_name() == "open") {
      auto selection = std::make_unique<Selection>();
      ::GetCursorPos(&selection->pointer);
      Open(std::move(selection), std::move(result));
    } else {
      result->NotImplemented();
    }
  });

  // A shortcut an excepted app keeps must reach it as an ordinary key, so
  // it is let go of while such an app is in front. The app in front also
  // brings its keyboard layout, which can move the shortcut's key.
  hook_ = ::SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                            nullptr, OnForeground, 0, 0,
                            WINEVENT_OUTOFCONTEXT);
}

Translator::~Translator() {
  if (hook_) ::UnhookWinEvent(hook_);
  instance_ = nullptr;
  Release();
  popup_ = nullptr;
  channel_ = nullptr;
  ::SetWindowLongPtrW(window_, GWLP_USERDATA, 0);
  // A reader's answer still queued would leak with the window.
  MSG message;
  while (::PeekMessageW(&message, window_, kSelection, kSelection, PM_REMOVE)) {
    delete reinterpret_cast<Selection*>(message.lParam);
  }
  ::DestroyWindow(window_);
}

// Takes the choices and answers how the shortcut stands: "on", "taken" when
// another program holds it, or "off".
const char* Translator::Configure(const flutter::EncodableMap* args) {
  // Let go first: the key may have changed.
  Release();
  scan_code_ = 0;
  modifiers_ = 0;
  kept_by_.clear();
  context_ = Value();
  if (args) {
    const auto code = args->find(Value("code"));
    if (code != args->end() && !code->second.IsNull()) {
      scan_code_ = static_cast<UINT>(code->second.LongValue());
    }
    if (Flag(*args, "control")) modifiers_ |= MOD_CONTROL;
    if (Flag(*args, "option")) modifiers_ |= MOD_ALT;
    if (Flag(*args, "shift")) modifiers_ |= MOD_SHIFT;
    if (Flag(*args, "command")) modifiers_ |= MOD_WIN;
    const auto kept = args->find(Value("keptBy"));
    if (kept != args->end()) {
      if (const auto* list =
              std::get_if<flutter::EncodableList>(&kept->second)) {
        for (const auto& entry : *list) {
          if (const auto* id = std::get_if<std::string>(&entry)) {
            kept_by_.push_back(Lower(Utf16(*id)));
          }
        }
      }
    }
    const auto context = args->find(Value("context"));
    if (context != args->end()) context_ = context->second;
  }
  return Register();
}

// Registers the shortcut, or lets go of it, as the front app and the
// settings ask.
const char* Translator::Register() {
  if (!scan_code_) {
    Release();
    return "off";
  }
  const HWND front = ::GetForegroundWindow();
  if (paused_ || IsKept(ProgramOf(front))) {
    Release();
    return "on";
  }
  // The key is chosen by its place, and Windows wants the name that the
  // layout in front gives it. Another app may use another layout.
  const UINT key =
      KeyAt(scan_code_, ::GetWindowThreadProcessId(front, nullptr));
  if (registered_ && key == key_) return "on";
  if (registered_ && (IsDown(key_) || IsDown(key))) {
    // The popup comes up while the key may still be down. Registering now
    // would count it as another press.
    ::SetTimer(window_, kLayoutTimer, kLayoutDelay, nullptr);
    return "on";
  }
  Release();
  key_ = key;
  registered_ = key && ::RegisterHotKey(window_, kHotKey,
                                        modifiers_ | MOD_NOREPEAT, key);
  return registered_ ? "on" : "taken";
}

void Translator::Release() {
  if (registered_) ::UnregisterHotKey(window_, kHotKey);
  registered_ = false;
}

bool Translator::IsKept(const std::wstring& program) const {
  return !program.empty() && std::find(kept_by_.begin(), kept_by_.end(),
                                       Lower(program)) != kept_by_.end();
}

void CALLBACK Translator::OnForeground(HWINEVENTHOOK, DWORD, HWND, LONG, LONG,
                                       DWORD, DWORD) {
  if (!instance_) return;
  instance_->Register();
  ::SetTimer(instance_->window_, kLayoutTimer, kLayoutDelay, nullptr);
}

void Translator::Pressed() {
  if (popup_ && popup_->open() && !popup_->pinned()) {
    popup_->Close(true);
    return;
  }
  auto selection = std::make_unique<Selection>();
  selection->window = ::GetForegroundWindow();
  selection->program = ProgramOf(selection->window);
  ::GetCursorPos(&selection->pointer);
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(selection->window, &process_id);
  const unsigned generation = ++generation_;
  if (!process_id || process_id == ::GetCurrentProcessId()) {
    // Asking this process would wait for the thread it is asked on.
    Open(std::move(selection), nullptr);
    return;
  }
  // UI Automation can take as long as the other app likes, and must not run
  // on a thread with windows. The thread owns its copy and is never joined.
  waiting_ = std::make_unique<Selection>(*selection);
  waiting_->known_empty = false;
  ::SetTimer(window_, kTimer, kPatience, nullptr);
  std::thread([window = window_, generation, copy = *selection]() mutable {
    auto read = std::make_unique<Selection>(std::move(copy));
    ReadSelection(*read);
    if (::PostMessageW(window, kSelection, generation,
                       reinterpret_cast<LPARAM>(read.get()))) {
      read.release();
    }
  }).detach();
}

void Translator::OnSelection(unsigned generation,
                             std::unique_ptr<Selection> selection) {
  if (generation != generation_ || !waiting_) return;
  Open(std::move(selection), nullptr);
}

void Translator::Open(std::unique_ptr<Selection> selection, Result result) {
  // The press answered here is the last one: a reader still at work for an
  // earlier one comes too late.
  ::KillTimer(window_, kTimer);
  waiting_ = nullptr;
  if (!popup_) {
    popup_ = std::make_unique<TranslatorPopup>(project_, [this] {
      channel_->InvokeMethod("openSettings", nullptr);
    });
    if (!popup_->valid()) {
      popup_ = nullptr;
      if (result) result->Success(Value(false));
      return;
    }
  }
  popup_->Open(std::move(selection), context_, std::move(result));
}

LRESULT CALLBACK Translator::WndProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) noexcept {
  auto* translator = reinterpret_cast<Translator*>(
      ::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (message == kSelection) {
    std::unique_ptr<Selection> selection(
        reinterpret_cast<Selection*>(lparam));
    if (translator) {
      translator->OnSelection(static_cast<unsigned>(wparam),
                              std::move(selection));
    }
    return 0;
  }
  if (translator) {
    if (message == WM_HOTKEY && wparam == kHotKey) {
      translator->Pressed();
      return 0;
    }
    if (message == WM_TIMER && wparam == kLayoutTimer) {
      ::KillTimer(window, kLayoutTimer);
      translator->Register();
      return 0;
    }
    if (message == WM_TIMER && wparam == kTimer) {
      // The reader is stuck in the other app. Its answer comes too late.
      auto selection = std::move(translator->waiting_);
      if (selection) translator->Open(std::move(selection), nullptr);
      return 0;
    }
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}
