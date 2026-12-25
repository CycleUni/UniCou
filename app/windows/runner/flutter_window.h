#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // com.cycleuni.unicou/projector (lib/shared/projector): keeps the display on
  // and the window full screen while a projector page is shown.
  void RegisterProjectorChannel();

  // com.cycleuni.unicou/desktop (lib/core/platform/desktop_shell.dart): dropped
  // files, the clipboard's picture and File Explorer.
  void RegisterDesktopChannel();
  void OnDropFiles(HDROP drop);

  // com.cycleuni.unicou/exam_protection
  // (lib/features/exam/exam_native_protection.dart): leaves the window out of
  // screenshots, recordings and screen sharing while a monitored exam is open.
  void RegisterExamProtectionChannel();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      projector_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      exam_protection_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
