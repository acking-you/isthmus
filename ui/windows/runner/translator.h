#ifndef RUNNER_TRANSLATOR_H_
#define RUNNER_TRANSLATOR_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

class TranslatorPopup;

// What is selected in the app in front, as UI Automation tells it. Reading
// it changes nothing, not even the clipboard.
struct Selection {
  std::optional<std::wstring> text;
  // The app said that nothing is selected, so copying is pointless.
  bool known_empty = true;
  // A password field: nothing is read or copied there.
  bool secure = false;
  bool editable = false;
  // Where the selection is, in physical screen pixels.
  std::optional<RECT> bounds;
  HWND window = nullptr;
  std::wstring program;
  POINT pointer{};
};

// The translator's global shortcut and popup. Dart decides everything else:
// the main app configures the shortcut over "isthmus/translator", and the
// popup, a Flutter engine of its own, is driven over
// "isthmus/translator_popup" (docs/translator.md).
class Translator {
 public:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;
  using Result = std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  Translator(const flutter::DartProject& project,
             flutter::BinaryMessenger* messenger);
  ~Translator();

  Translator(const Translator&) = delete;
  Translator& operator=(const Translator&) = delete;

 private:
  static LRESULT CALLBACK WndProc(HWND, UINT, WPARAM, LPARAM) noexcept;
  static void CALLBACK OnForeground(HWINEVENTHOOK, DWORD, HWND, LONG, LONG,
                                    DWORD, DWORD);
  // The one instance, for the event hook, which carries no context.
  static Translator* instance_;

  const char* Configure(const flutter::EncodableMap* args);
  const char* Register();
  void Release();
  bool IsKept(const std::wstring& program) const;
  void Pressed();
  void OnSelection(unsigned generation, std::unique_ptr<Selection> selection);
  void Open(std::unique_ptr<Selection> selection, Result result);

  flutter::DartProject project_;
  std::unique_ptr<Channel> channel_;
  std::unique_ptr<TranslatorPopup> popup_;
  // A message-only window for the shortcut and the reader thread's answer.
  HWND window_ = nullptr;
  HWINEVENTHOOK hook_ = nullptr;
  // The chosen key's scan code, or 0 while the translator is off.
  UINT scan_code_ = 0;
  UINT modifiers_ = 0;
  bool registered_ = false;
  // The virtual key it was last registered with.
  UINT key_ = 0;
  // Settings is recording a new shortcut and has to see the old one.
  bool paused_ = false;
  std::vector<std::wstring> kept_by_;
  flutter::EncodableValue context_;
  // The press being answered. A reader that answers late is ignored.
  unsigned generation_ = 0;
  std::unique_ptr<Selection> waiting_;
};

#endif  // RUNNER_TRANSLATOR_H_
