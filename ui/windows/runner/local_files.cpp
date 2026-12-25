#include "local_files.h"

#include <shlobj.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <memory>
#include <utility>

using Microsoft::WRL::ComPtr;

std::optional<std::vector<std::wstring>> PickPaths(HWND owner, Pick pick) {
  ComPtr<IFileOpenDialog> picker;
  FILEOPENDIALOGOPTIONS options = 0;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&picker))) ||
      FAILED(picker->GetOptions(&options))) {
    return std::nullopt;
  }
  options |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR | FOS_NODEREFERENCELINKS |
             FOS_DONTADDTORECENT;
  if (pick != Pick::kFiles) options |= FOS_PICKFOLDERS;
  if (pick != Pick::kOneFolder) options |= FOS_ALLOWMULTISELECT;
  if (FAILED(picker->SetOptions(options))) return std::nullopt;
  const HRESULT shown = picker->Show(owner);
  std::vector<std::wstring> paths;
  if (shown == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return paths;
  ComPtr<IShellItemArray> items;
  DWORD count = 0;
  if (FAILED(shown) || FAILED(picker->GetResults(&items)) ||
      FAILED(items->GetCount(&count))) {
    return std::nullopt;
  }
  for (DWORD i = 0; i < count; ++i) {
    ComPtr<IShellItem> item;
    PWSTR path = nullptr;
    if (SUCCEEDED(items->GetItemAt(i, &item)) &&
        SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
      paths.emplace_back(path);
      ::CoTaskMemFree(path);
    }
  }
  return paths;
}

namespace {
// Ask for a thumbnail only. When the shell would return a generic icon,
// let the app draw its own file type instead.
std::vector<uint8_t> Thumbnail(const std::wstring& path) {
  ComPtr<IShellItemImageFactory> images;
  ComPtr<IWICImagingFactory> factory;
  HBITMAP bitmap = nullptr;
  if (FAILED(::SHCreateItemFromParsingName(path.c_str(), nullptr,
                                           IID_PPV_ARGS(&images))) ||
      FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory))) ||
      FAILED(images->GetImage({640, 640}, SIIGBF_THUMBNAILONLY, &bitmap))) {
    return {};
  }
  ComPtr<IWICBitmap> source;
  HRESULT converted = factory->CreateBitmapFromHBITMAP(
      bitmap, nullptr, WICBitmapIgnoreAlpha, &source);
  ::DeleteObject(bitmap);
  if (FAILED(converted)) return {};
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IWICBitmapSource> pixels;
  UINT width = 0, height = 0;
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  if (FAILED(source->GetSize(&width, &height)) || width > 640 || height > 640 ||
      FAILED(::CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(
          factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(width, height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(::WICConvertBitmapSource(format, source.Get(), &pixels)) ||
      FAILED(frame->WriteSource(pixels.Get(), nullptr)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }
  STATSTG stats{};
  if (FAILED(stream->Stat(&stats, STATFLAG_NONAME)) ||
      stats.cbSize.QuadPart > 4 * 1024 * 1024 ||
      FAILED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) {
    return {};
  }
  std::vector<uint8_t> data(stats.cbSize.LowPart);
  if (stream->Read(data.data(), stats.cbSize.LowPart, nullptr) != S_OK)
    return {};
  return data;
}

std::optional<FilePreview> Inspect(const std::wstring& path) {
  // Avoid network paths, offline files and cloud placeholders. A drop can
  // still be sent without a preview. Never enumerate a folder here.
  if (path.size() < 3 || path[1] != L':' || path[2] != L'\\' ||
      path.find(L'\0') != std::wstring::npos) {
    return std::nullopt;
  }
  const UINT drive = ::GetDriveTypeW(path.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE) return std::nullopt;
  WIN32_FILE_ATTRIBUTE_DATA data{};
  if (!::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &data))
    return std::nullopt;
  FilePreview info;
  info.folder = (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
  if (info.folder) return info;
  info.bytes =
      (static_cast<int64_t>(data.nFileSizeHigh) << 32) | data.nFileSizeLow;
  constexpr DWORD unavailable =
      FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE |
      FILE_ATTRIBUTE_RECALL_ON_OPEN | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS;
  if (!(data.dwFileAttributes & unavailable) &&
      ::PathMatchSpecW(
          path.c_str(),
          L"*.jpg;*.jpeg;*.gif;*.png;*.bmp;*.tiff;*.heic;*.heif;*.webp;"
          L"*.mov;*.mp4;*.m4v;*.avi;*.mkv;*.webm")) {
    info.thumbnail = Thumbnail(path);
  }
  return info;
}

struct PreviewRequest {
  std::wstring path;
  OnPreview reply;
};

DWORD WINAPI ReadPreview(void* raw) {
  std::unique_ptr<PreviewRequest> request(static_cast<PreviewRequest*>(raw));
  if (FAILED(::CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
    request->reply(std::nullopt);
    return 0;
  }
  auto preview = Inspect(request->path);
  ::CoUninitialize();
  request->reply(std::move(preview));
  return 0;
}
}  // namespace

void PreviewFile(std::wstring path, OnPreview reply) {
  auto* request = new PreviewRequest{std::move(path), std::move(reply)};
  if (!::QueueUserWorkItem(ReadPreview, request, WT_EXECUTEDEFAULT)) {
    request->reply(std::nullopt);
    delete request;
  }
}
