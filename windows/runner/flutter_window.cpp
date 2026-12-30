#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "single_instance.h"

namespace {

constexpr size_t kMaxPendingOpenFiles = 256;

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
  inknotes::RegisterPrimaryInstanceWindow(GetHandle());
  file_open_channel_ready_ = false;
  file_open_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          inknotes::kDesktopFileOpenChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  file_open_channel_->SetMethodCallHandler(
      [this](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
              result) {
        if (call.method_name() ==
            inknotes::kDesktopFileOpenGetPendingMethodName) {
          file_open_channel_ready_ = true;
          flutter::EncodableList encoded_paths;
          encoded_paths.reserve(pending_open_files_.size());
          for (const auto& path : pending_open_files_) {
            encoded_paths.emplace_back(path);
          }
          pending_open_files_.clear();
          result->Success(flutter::EncodableValue(std::move(encoded_paths)));
          return;
        }
        result->NotImplemented();
      });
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

void FlutterWindow::OnDestroy() {
  inknotes::UnregisterPrimaryInstanceWindow(GetHandle());
  file_open_channel_ready_ = false;
  pending_open_files_.clear();
  if (file_open_channel_) {
    file_open_channel_->SetMethodCallHandler(nullptr);
    file_open_channel_.reset();
  }

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::EnqueueOrDispatchOpenFiles(std::vector<std::string> paths) {
  if (paths.empty()) return;
  if (file_open_channel_ready_ && file_open_channel_) {
    flutter::EncodableList encoded_paths;
    encoded_paths.reserve(paths.size());
    for (const auto& path : paths) {
      encoded_paths.emplace_back(path);
    }
    file_open_channel_->InvokeMethod(
        inknotes::kDesktopFileOpenMethodName,
        std::make_unique<flutter::EncodableValue>(std::move(encoded_paths)));
    return;
  }
  for (auto& path : paths) {
    if (pending_open_files_.size() >= kMaxPendingOpenFiles) {
      break;
    }
    pending_open_files_.push_back(std::move(path));
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_COPYDATA) {
    const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (inknotes::IsValidSingleInstanceCopyData(cds)) {
      inknotes::BringWindowToForeground(hwnd);
      auto paths = inknotes::DeserializeArgumentsFromCopyData(cds);
      EnqueueOrDispatchOpenFiles(std::move(paths));
      return TRUE;
    }
  }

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
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
