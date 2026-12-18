// Exercise the registered OLE destination with a private, in-memory selection.
// No Explorer instance, pointer input or clipboard are needed.
#include <windows.h>
#include <shlobj.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>

#include "../windows/runner/drop_corner.h"

namespace {
void Check(bool ok, const char* message) {
  if (ok) return;
  std::fprintf(stderr, "Drop corner: %s\n", message);
  std::exit(EXIT_FAILURE);
}

IDataObject* Selection(const std::vector<std::wstring>& paths) {
  IDataObject* data = nullptr;
  Check(SUCCEEDED(::SHCreateDataObject(nullptr, 0, nullptr, nullptr,
                                       IID_PPV_ARGS(&data))),
        "create selection");
  std::wstring names;
  for (const auto& path : paths) {
    names += path;
    names += L'\0';
  }
  const size_t bytes = (names.size() + 1) * sizeof(wchar_t);
  STGMEDIUM medium{};
  medium.tymed = TYMED_HGLOBAL;
  medium.hGlobal = ::GlobalAlloc(GHND, sizeof(DROPFILES) + bytes);
  auto* files = static_cast<DROPFILES*>(::GlobalLock(medium.hGlobal));
  Check(files != nullptr, "allocate selection");
  files->pFiles = sizeof(DROPFILES);
  files->fWide = TRUE;
  std::memcpy(files + 1, names.c_str(), bytes);
  ::GlobalUnlock(medium.hGlobal);
  FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  Check(SUCCEEDED(data->SetData(&format, &medium, TRUE)), "offer file paths");
  return data;
}
}  // namespace

/// Only a completed copy delivers files. A source may hold a target after
/// the user disables the feature, including during application shutdown.
int main() {
  Check(SUCCEEDED(::OleInitialize(nullptr)), "initialize OLE");
  std::vector<std::wstring> paths{L"C:\\\u7167\u7247", L"C:\\two words.txt",
                                  L"C:\\" + std::wstring(320, L'a')};
  auto* data = Selection(paths);
  std::vector<std::vector<std::wstring>> deliveries;
  DropCorner corner;
  std::ifstream file("assets/tray/tray_icon@2x.png", std::ios::binary);
  std::vector<uint8_t> png;
  char byte;
  while (file.get(byte)) png.push_back(static_cast<uint8_t>(byte));
  Check(!png.empty(), "load fixture PNG");
  Check(!corner.Enable({}, png, [](const auto&) {}), "reject missing artwork");
  auto* target = corner.Enable(
      png, png, [&](const auto& items) { deliveries.push_back(items); });
  Check(target != nullptr, "register target");
  DWORD effect = DROPEFFECT_MOVE;
  target->DragEnter(data, 0, {}, &effect);
  Check(effect == DROPEFFECT_NONE, "refuse move");
  target->DragLeave();
  effect = DROPEFFECT_COPY | DROPEFFECT_MOVE;
  target->DragEnter(data, 0, {}, &effect);
  Check(effect == DROPEFFECT_COPY, "advertise copy");
  target->DragLeave();
  Check(deliveries.empty(), "leave without staging");
  target->DragEnter(data, 0, {}, &effect);
  target->Drop(data, 0, {}, &effect);
  Check(effect == DROPEFFECT_COPY && deliveries.size() == 1 &&
            deliveries.front() == paths,
        "copy every path in order");
  target->AddRef();
  target->DragEnter(data, 0, {}, &effect);
  corner.Disable();
  target->Drop(data, 0, {}, &effect);
  Check(effect == DROPEFFECT_NONE && deliveries.size() == 1,
        "ignore late drop");
  target->Release();
  data->Release();
  ::OleUninitialize();
  return EXIT_SUCCESS;
}
