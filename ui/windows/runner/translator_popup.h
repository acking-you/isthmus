#ifndef RUNNER_TRANSLATOR_POPUP_H_
#define RUNNER_TRANSLATOR_POPUP_H_

#include <flutter/flutter_view_controller.h>

#include "translator.h"

// The popup: a borderless, topmost window holding a Flutter view of its
// own. It takes the keyboard while it is open and gives it back to the app
// it came from.
class TranslatorPopup {
 public:
  TranslatorPopup(const flutter::DartProject& project,
                  std::function<void()> on_settings);
  ~TranslatorPopup();

  TranslatorPopup(const TranslatorPopup&) = delete;
  TranslatorPopup& operator=(const TranslatorPopup&) = delete;

  bool valid() const { return controller_ != nullptr; }
  bool open() const { return open_; }
  bool pinned() const { return pinned_; }

  // Hands `selection` to the popup's Dart side, which asks to be shown once
  // it has the text. Nothing takes the keyboard before that, so the app in
  // front can still be asked to copy. `result` hears whether it came up.
  void Open(std::unique_ptr<Selection> selection,
            const flutter::EncodableValue& context, Translator::Result result);
  void Close(bool notify);

 private:
  static LRESULT CALLBACK WndProc(HWND, UINT, WPARAM, LPARAM) noexcept;
  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam) noexcept;
  void OnCall(const flutter::MethodCall<flutter::EncodableValue>& call,
              Translator::Result result);
  double Show(const std::string& anchor);
  void Resize(double height);
  // From the edge that stays put to the screen's, in physical pixels.
  LONG Room(const RECT& frame) const;
  bool GiveBack();
  void Cloak(bool cloaked);
  RECT Frame() const;

  HWND window_ = nullptr;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<Translator::Channel> channel_;
  std::function<void()> on_settings_;
  std::unique_ptr<Selection> selection_ = std::make_unique<Selection>();
  // The popup's Dart side is listening.
  bool ready_ = false;
  std::unique_ptr<flutter::EncodableValue> pending_;
  Translator::Result opened_;
  bool open_ = false;
  bool pinned_ = false;
  // The bottom edge stays put, since the popup sits above the selection.
  bool grows_up_ = false;
  // The user went on to another window before the popup came up, so the
  // text may be from there and is not pasted anywhere.
  bool moved_on_ = false;
  // Hidden from the screen until its content has a size.
  bool cloaked_ = false;
  // `Show` sizes the window for the screen it puts it on.
  bool placing_ = false;
  // The height asked for, which another screen's scale applies to anew.
  double height_ = 0;
};

#endif  // RUNNER_TRANSLATOR_POPUP_H_
