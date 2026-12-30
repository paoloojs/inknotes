#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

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
  void EnqueueOrDispatchOpenFiles(std::vector<std::string> paths);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Platform channel forwarding warm-start file-open arguments to Dart.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      file_open_channel_;

  // Tracks whether Dart has completed the file-open readiness handshake.
  bool file_open_channel_ready_ = false;

  // Cold-start buffer for WM_COPYDATA paths received before Dart is ready.
  std::vector<std::string> pending_open_files_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
