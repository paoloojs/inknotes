// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

#include <cstddef>
#include <string>
#include <vector>

namespace inknotes {

// Named per-user mutex preventing multiple desktop instances.
constexpr wchar_t kSingleInstanceMutexName[] =
    L"Local\\InkNotes_SingleInstance_Mutex";

// Window property tag identifying InkNotes' primary Win32 top-level window.
constexpr wchar_t kSingleInstanceWindowProp[] =
    L"InkNotes_SingleInstance_MainWindow";

// MethodChannel name shared across Windows and Linux desktop runners.
constexpr char kDesktopFileOpenChannelName[] = "inknotes/desktop_file_open";

// Method invoked on the MethodChannel with an EncodableList of UTF-8 paths.
constexpr char kDesktopFileOpenMethodName[] = "openFiles";

// Method invoked by Dart once its MethodChannel handler is ready to drain
// buffered cold-start file-open paths from the native runner.
constexpr char kDesktopFileOpenGetPendingMethodName[] = "getPendingFiles";

// Unique magic tag ('INKF') validated on incoming WM_COPYDATA payloads.
constexpr ULONG_PTR kCopyDataMagic = 0x494E4B46UL;

// Hard upper bound (64 KiB) for serialized WM_COPYDATA argument payloads.
constexpr size_t kMaxCopyDataBytes = 64 * 1024;

// RAII wrapper owning the single-instance named mutex for the lifetime of the
// primary process.
class SingleInstanceGuard {
 public:
  SingleInstanceGuard();
  ~SingleInstanceGuard();

  SingleInstanceGuard(const SingleInstanceGuard&) = delete;
  SingleInstanceGuard& operator=(const SingleInstanceGuard&) = delete;

  // Returns true if this process is the primary InkNotes instance.
  bool IsPrimaryInstance() const;

 private:
  HANDLE mutex_ = nullptr;
  bool already_exists_ = false;
};

// Marks |hwnd| as the active primary InkNotes window.
void RegisterPrimaryInstanceWindow(HWND hwnd);

// Removes the primary-window property marker from |hwnd|.
void UnregisterPrimaryInstanceWindow(HWND hwnd);

// Restores (if minimized) and brings |hwnd| to the foreground.
void BringWindowToForeground(HWND hwnd);

// Returns true when |cds| carries InkNotes' magic tag within the 64 KiB cap.
bool IsValidSingleInstanceCopyData(const COPYDATASTRUCT* cds);

// Serializes UTF-8 CLI arguments as NUL-delimited bytes capped at 64 KiB.
std::string SerializeArgumentsForCopyData(
    const std::vector<std::string>& args);

// Extracts UTF-8 CLI arguments from a validated InkNotes WM_COPYDATA struct.
std::vector<std::string> DeserializeArgumentsFromCopyData(
    const COPYDATASTRUCT* cds);

// Locates the primary InkNotes window, brings it to the foreground, and
// forwards |args| via non-blocking SendMessageTimeoutW(WM_COPYDATA).
bool ForwardToPrimaryInstance(const std::vector<std::string>& args);

}  // namespace inknotes

#endif  // RUNNER_SINGLE_INSTANCE_H_
