#ifndef RUNNER_LOCAL_FILES_H_
#define RUNNER_LOCAL_FILES_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

struct FilePreview {
  bool folder = false;
  int64_t bytes = 0;
  std::vector<uint8_t> thumbnail;
};

enum class Pick { kFiles, kFolders, kOneFolder };

// Empty when cancelled, nullopt when Windows could not open the picker.
std::optional<std::vector<std::wstring>> PickPaths(HWND owner, Pick pick);

// Runs on a worker. The callback may only reply to the original method call.
using OnPreview = std::function<void(std::optional<FilePreview>)>;
void PreviewFile(std::wstring path, OnPreview reply);

#endif  // RUNNER_LOCAL_FILES_H_
