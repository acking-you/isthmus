#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <ole2.h>

#include <functional>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Keep local and portable copies independent. A shortcut hands off to the
// same executable and data directory in this desktop session.
std::wstring InstanceKey() {
  std::wstring path(32768, L'\0');
  path.resize(::GetModuleFileNameW(nullptr, path.data(),
                                   static_cast<DWORD>(path.size())));
  std::wstring data(32768, L'\0');
  data.resize(::GetEnvironmentVariableW(L"ISTHMUS_DATA_DIR", data.data(),
                                        static_cast<DWORD>(data.size())));
  path += L"|" + data;
  ::CharLowerBuffW(path.data(), static_cast<DWORD>(path.size()));
  return L"Local\\dev.acking.isthmus." +
         std::to_wstring(std::hash<std::wstring>{}(path));
}

// Serialize discovery and creation, including two launches before the
// first frame. No lock is held while the app processes window messages.
class LaunchGuard {
 public:
  explicit LaunchGuard(const std::wstring& key)
      : mutex_(::CreateMutexW(nullptr, FALSE, key.c_str())) {
    if (mutex_) {
      const DWORD wait = ::WaitForSingleObject(mutex_, 10000);
      acquired_ = wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED;
    }
  }

  ~LaunchGuard() {
    if (acquired_) ::ReleaseMutex(mutex_);
    if (mutex_) ::CloseHandle(mutex_);
  }

  bool acquired() const { return acquired_; }

 private:
  HANDLE mutex_;
  bool acquired_ = false;
};

bool Reopen(const std::wstring& key) {
  HWND window = nullptr;
  while ((window = ::FindWindowExW(nullptr, window, Win32Window::kClassName,
                                   nullptr)) != nullptr) {
    if (!::GetPropW(window, key.c_str())) continue;
    DWORD owner = 0;
    ::GetWindowThreadProcessId(window, &owner);
    ::AllowSetForegroundWindow(owner);
    return ::PostMessageW(window, FlutterWindow::kReopen, 0, 0) != FALSE;
  }
  return false;
}

int Run() {
  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  const auto key = InstanceKey();
  {
    LaunchGuard guard(key);
    if (!guard.acquired()) return EXIT_FAILURE;
    if (Reopen(key)) return EXIT_SUCCESS;
    if (!window.Create(L"Isthmus", {10, 10}, {1280, 720})) {
      return EXIT_FAILURE;
    }
    ::SetPropW(window.GetHandle(), key.c_str(), window.GetHandle());
    window.SetQuitOnClose(true);
  }

  ::MSG msg{};
  BOOL status;
  while ((status = ::GetMessage(&msg, nullptr, 0, 0)) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // Flutter's required exit posts WM_QUIT directly. Deliver WM_DESTROY
  // while the controller and COM are still alive so plugin callbacks
  // cannot reach a partially destructed engine.
  if (window.GetHandle()) {
    ::RemovePropW(window.GetHandle(), key.c_str());
    ::DestroyWindow(window.GetHandle());
  }
  return status == -1 ? EXIT_FAILURE : static_cast<int>(msg.wParam);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // The corner and window are OLE drag destinations on this STA.
  if (FAILED(::OleInitialize(nullptr))) {
    return EXIT_FAILURE;
  }
  const int result = Run();
  ::OleUninitialize();
  return result;
}
