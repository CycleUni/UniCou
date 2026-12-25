#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <optional>
#include <string>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

// Windows 10 2004 and later; older SDKs do not name it.
#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace {

std::wstring Utf16FromUtf8(const std::string& text) {
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        wide.data(), length);
  return wide;
}

// Opens File Explorer with the file selected.
void Reveal(const std::string& path) {
  PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(Utf16FromUtf8(path).c_str());
  if (item != nullptr) {
    ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
    ::ILFree(item);
  }
}

// The clipboard's picture, for programs that put one there as PNG (the Snipping
// Tool, browsers, Office). Empty otherwise.
std::vector<uint8_t> ClipboardPng(HWND window) {
  std::vector<uint8_t> png;
  const UINT format = ::RegisterClipboardFormatW(L"PNG");
  if (!::IsClipboardFormatAvailable(format) || !::OpenClipboard(window)) {
    return png;
  }
  if (HANDLE handle = ::GetClipboardData(format)) {
    if (const void* data = ::GlobalLock(handle)) {
      const auto* bytes = static_cast<const uint8_t*>(data);
      png.assign(bytes, bytes + ::GlobalSize(handle));
      ::GlobalUnlock(handle);
    }
  }
  ::CloseClipboard();
  return png;
}

// Leaves the window out of captures, or shows it in them as a black area where
// Windows cannot leave it out (before Windows 10 2004). Best effort.
void ExcludeFromCapture(HWND window, bool on) {
  if (!on) {
    ::SetWindowDisplayAffinity(window, WDA_NONE);
  } else if (!::SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE)) {
    ::SetWindowDisplayAffinity(window, WDA_MONITOR);
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterProjectorChannel();
  RegisterDesktopChannel();
  RegisterExamProtectionChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterProjectorChannel() {
  projector_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.cycleuni.unicou/projector",
          &flutter::StandardMethodCodec::GetInstance());
  projector_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const bool* argument =
            call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
        const bool on = argument != nullptr && *argument;
        if (call.method_name() == "keepAwake") {
          SetThreadExecutionState(
              on ? ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED
                 : ES_CONTINUOUS);
          result->Success();
        } else if (call.method_name() == "isFullscreen") {
          result->Success(flutter::EncodableValue(IsFullscreen()));
        } else if (call.method_name() == "setFullscreen") {
          SetFullscreen(on);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::RegisterDesktopChannel() {
  desktop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.cycleuni.unicou/desktop",
          &flutter::StandardMethodCodec::GetInstance());
  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const flutter::EncodableValue* argument = call.arguments();
        if (call.method_name() == "acceptDrops") {
          const bool* on = argument ? std::get_if<bool>(argument) : nullptr;
          ::DragAcceptFiles(GetHandle(), on != nullptr && *on);
          result->Success();
        } else if (call.method_name() == "reveal") {
          if (const std::string* path =
                  argument ? std::get_if<std::string>(argument) : nullptr) {
            Reveal(*path);
          }
          result->Success();
        } else if (call.method_name() == "clipboardImage") {
          std::vector<uint8_t> png = ClipboardPng(GetHandle());
          if (png.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(std::move(png)));
          }
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::RegisterExamProtectionChannel() {
  exam_protection_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.cycleuni.unicou/exam_protection",
          &flutter::StandardMethodCodec::GetInstance());
  exam_protection_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setActive") {
          const bool* on =
              call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
          ExcludeFromCapture(GetHandle(), on != nullptr && *on);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::OnDropFiles(HDROP drop) {
  flutter::EncodableList paths;
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    std::wstring path(::DragQueryFileW(drop, i, nullptr, 0) + 1, L'\0');
    ::DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size()));
    paths.push_back(flutter::EncodableValue(Utf8FromUtf16(path.c_str())));
  }
  ::DragFinish(drop);
  if (desktop_channel_) {
    desktop_channel_->InvokeMethod(
        "drop", std::make_unique<flutter::EncodableValue>(std::move(paths)));
  }
}

void FlutterWindow::OnDestroy() {
  exam_protection_channel_ = nullptr;
  desktop_channel_ = nullptr;
  projector_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_DROPFILES:
      OnDropFiles(reinterpret_cast<HDROP>(wparam));
      return 0;

    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
