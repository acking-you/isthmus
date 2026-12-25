#include "translator_selection.h"

#include <objbase.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <algorithm>

using Microsoft::WRL::ComPtr;

namespace {

// An app that answers slower than this is asked to copy instead.
constexpr DWORD kPatience = 400;
// The most text taken: past any provider's limit already.
constexpr int kLimit = 1'000'000;

// The union of the range's line rectangles that lie on a screen.
std::optional<RECT> BoundsOf(IUIAutomationTextRange* range) {
  SAFEARRAY* array = nullptr;
  if (FAILED(range->GetBoundingRectangles(&array)) || !array) {
    return std::nullopt;
  }
  std::optional<RECT> bounds;
  LONG last = -1;
  double* values = nullptr;
  if (SUCCEEDED(::SafeArrayGetUBound(array, 1, &last)) &&
      SUCCEEDED(
          ::SafeArrayAccessData(array, reinterpret_cast<void**>(&values)))) {
    // Left, top, width and height, one group a line.
    for (LONG i = 0; i + 3 <= last; i += 4) {
      const RECT line{static_cast<LONG>(values[i]),
                      static_cast<LONG>(values[i + 1]),
                      static_cast<LONG>(values[i] + values[i + 2]),
                      static_cast<LONG>(values[i + 1] + values[i + 3])};
      if (line.bottom <= line.top ||
          !::MonitorFromRect(&line, MONITOR_DEFAULTTONULL)) {
        continue;
      }
      if (!bounds) {
        bounds = line;
      } else {
        bounds->left = std::min(bounds->left, line.left);
        bounds->top = std::min(bounds->top, line.top);
        bounds->right = std::max(bounds->right, line.right);
        bounds->bottom = std::max(bounds->bottom, line.bottom);
      }
    }
    ::SafeArrayUnaccessData(array);
  }
  ::SafeArrayDestroy(array);
  return bounds;
}

void ReadFocused(IUIAutomation* automation, Selection& selection) {
  ComPtr<IUIAutomationElement> focused;
  if (FAILED(automation->GetFocusedElement(&focused)) || !focused) return;

  BOOL secure = FALSE;
  if (SUCCEEDED(focused->get_CurrentIsPassword(&secure)) && secure) {
    selection.secure = true;
    selection.known_empty = true;
    return;
  }

  ComPtr<IUIAutomationValuePattern> value;
  BOOL read_only = TRUE;
  if (SUCCEEDED(focused->GetCurrentPatternAs(UIA_ValuePatternId,
                                             IID_PPV_ARGS(&value))) &&
      value && SUCCEEDED(value->get_CurrentIsReadOnly(&read_only))) {
    selection.editable = !read_only;
  }

  ComPtr<IUIAutomationTextPattern> pattern;
  if (FAILED(focused->GetCurrentPatternAs(UIA_TextPatternId,
                                          IID_PPV_ARGS(&pattern))) ||
      !pattern) {
    return;
  }
  if (!value) {
    // A document without a value (Word, a rich edit) says through its text
    // whether it can be changed.
    ComPtr<IUIAutomationTextRange> document;
    VARIANT attribute;
    ::VariantInit(&attribute);
    if (SUCCEEDED(pattern->get_DocumentRange(&document)) && document &&
        SUCCEEDED(document->GetAttributeValue(UIA_IsReadOnlyAttributeId,
                                              &attribute))) {
      selection.editable =
          attribute.vt == VT_BOOL && attribute.boolVal == VARIANT_FALSE;
    }
    ::VariantClear(&attribute);
  }
  ComPtr<IUIAutomationTextRangeArray> ranges;
  int count = 0;
  if (FAILED(pattern->GetSelection(&ranges)) || !ranges ||
      FAILED(ranges->get_Length(&count))) {
    return;
  }
  std::wstring text;
  for (int i = 0; i < count; ++i) {
    ComPtr<IUIAutomationTextRange> range;
    BSTR part = nullptr;
    if (FAILED(ranges->GetElement(i, &range)) || !range ||
        FAILED(range->GetText(kLimit, &part)) || !part) {
      continue;
    }
    // Only the start of it was taken, which must not replace all of it.
    if (::SysStringLen(part) >= static_cast<UINT>(kLimit)) {
      selection.editable = false;
    }
    if (::SysStringLen(part) > 0) {
      if (!text.empty()) text += L'\n';
      text.append(part, ::SysStringLen(part));
      if (!selection.bounds) selection.bounds = BoundsOf(range.Get());
    }
    ::SysFreeString(part);
  }
  if (text.empty()) {
    selection.known_empty = true;
  } else {
    selection.text = std::move(text);
  }
}

}  // namespace

void ReadSelection(Selection& selection) {
  selection.known_empty = false;
  if (FAILED(::CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return;
  {
    ComPtr<IUIAutomation2> automation;
    if (SUCCEEDED(::CoCreateInstance(__uuidof(CUIAutomation8), nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&automation)))) {
      automation->put_ConnectionTimeout(kPatience);
      automation->put_TransactionTimeout(kPatience);
      ReadFocused(automation.Get(), selection);
      // The user went on to another window, and the text may be from there.
      if (::GetForegroundWindow() != selection.window) {
        selection.editable = false;
      }
    }
  }
  ::CoUninitialize();
}

std::wstring ProgramOf(HWND window) {
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(window, &process_id);
  if (!process_id) return {};
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (!process) return {};
  wchar_t path[1024];
  DWORD length = ARRAYSIZE(path);
  const BOOL read = ::QueryFullProcessImageNameW(process, 0, path, &length);
  ::CloseHandle(process);
  if (!read) return {};
  const std::wstring full(path, length);
  const auto slash = full.find_last_of(L'\\');
  return slash == std::wstring::npos ? full : full.substr(slash + 1);
}
