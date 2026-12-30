// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
#include "single_instance.h"

#include <cstdint>
#include <cstring>
#include <cwchar>
#include <iterator>

namespace inknotes {

namespace {

constexpr wchar_t kFlutterWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr UINT kSendMessageTimeoutMs = 3000;
constexpr ULONGLONG kFindWindowMaxWaitMs = 5000;
constexpr DWORD kFindWindowInitialDelayMs = 25;
constexpr DWORD kFindWindowMaxDelayMs = 200;

BOOL CALLBACK EnumPrimaryWindowProc(HWND hwnd, LPARAM lparam) {
  if (::GetPropW(hwnd, kSingleInstanceWindowProp) == nullptr) {
    return TRUE;
  }

  wchar_t class_name[64] = {};
  const int len =
      ::GetClassNameW(hwnd, class_name, static_cast<int>(std::size(class_name)));
  if (len <= 0 || std::wcscmp(class_name, kFlutterWindowClassName) != 0) {
    return TRUE;
  }

  auto* found = reinterpret_cast<HWND*>(lparam);
  *found = hwnd;
  return FALSE;
}

HWND FindPrimaryInstanceWindow() {
  const ULONGLONG start = ::GetTickCount64();
  DWORD delay_ms = kFindWindowInitialDelayMs;
  while (true) {
    HWND target = nullptr;
    ::EnumWindows(EnumPrimaryWindowProc, reinterpret_cast<LPARAM>(&target));
    if (target != nullptr) {
      return target;
    }
    const ULONGLONG elapsed = ::GetTickCount64() - start;
    if (elapsed >= kFindWindowMaxWaitMs) {
      break;
    }
    const ULONGLONG remaining = kFindWindowMaxWaitMs - elapsed;
    const DWORD sleep_ms =
        remaining < delay_ms ? static_cast<DWORD>(remaining) : delay_ms;
    ::Sleep(sleep_ms);
    if (delay_ms < kFindWindowMaxDelayMs) {
      const DWORD next_delay = delay_ms * 2;
      delay_ms =
          next_delay < kFindWindowMaxDelayMs ? next_delay : kFindWindowMaxDelayMs;
    }
  }
  return nullptr;
}

}  // namespace

SingleInstanceGuard::SingleInstanceGuard() {
  mutex_ = ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutexName);
  if (mutex_ != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    already_exists_ = true;
  }
}

SingleInstanceGuard::~SingleInstanceGuard() {
  if (mutex_ != nullptr) {
    ::CloseHandle(mutex_);
    mutex_ = nullptr;
  }
}

bool SingleInstanceGuard::IsPrimaryInstance() const {
  return !already_exists_;
}

void RegisterPrimaryInstanceWindow(HWND hwnd) {
  if (hwnd == nullptr) return;
  ::SetPropW(hwnd, kSingleInstanceWindowProp,
             reinterpret_cast<HANDLE>(static_cast<uintptr_t>(1)));
}

void UnregisterPrimaryInstanceWindow(HWND hwnd) {
  if (hwnd == nullptr) return;
  ::RemovePropW(hwnd, kSingleInstanceWindowProp);
}

void BringWindowToForeground(HWND hwnd) {
  if (hwnd == nullptr) return;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
}

bool IsValidSingleInstanceCopyData(const COPYDATASTRUCT* cds) {
  if (cds == nullptr) return false;
  if (cds->dwData != kCopyDataMagic) return false;
  if (cds->cbData > kMaxCopyDataBytes) return false;
  if (cds->cbData > 0 && cds->lpData == nullptr) return false;
  return true;
}

std::string SerializeArgumentsForCopyData(
    const std::vector<std::string>& args) {
  std::string payload;
  for (const auto& arg : args) {
    if (arg.empty()) continue;
    // Skip any argument that embeds NUL bytes or exceeds the remaining budget.
    if (arg.find('\0') != std::string::npos) continue;
    const size_t needed = payload.empty() ? arg.size() : arg.size() + 1;
    if (payload.size() + needed > kMaxCopyDataBytes) {
      break;
    }
    if (!payload.empty()) {
      payload.push_back('\0');
    }
    payload.append(arg);
  }
  return payload;
}

std::vector<std::string> DeserializeArgumentsFromCopyData(
    const COPYDATASTRUCT* cds) {
  std::vector<std::string> result;
  if (!IsValidSingleInstanceCopyData(cds) || cds->cbData == 0) {
    return result;
  }

  const char* data = static_cast<const char*>(cds->lpData);
  const size_t total = static_cast<size_t>(cds->cbData);
  size_t start = 0;
  while (start < total) {
    size_t end = start;
    while (end < total && data[end] != '\0') {
      ++end;
    }
    if (end > start) {
      result.emplace_back(data + start, end - start);
    }
    start = end + 1;
  }
  return result;
}

bool ForwardToPrimaryInstance(const std::vector<std::string>& args) {
  HWND target = FindPrimaryInstanceWindow();
  if (target == nullptr) {
    return false;
  }

  DWORD target_pid = 0;
  ::GetWindowThreadProcessId(target, &target_pid);
  if (target_pid != 0) {
    ::AllowSetForegroundWindow(target_pid);
  }

  BringWindowToForeground(target);

  std::string payload = SerializeArgumentsForCopyData(args);
  COPYDATASTRUCT cds{};
  cds.dwData = kCopyDataMagic;
  cds.cbData = static_cast<DWORD>(payload.size());
  cds.lpData = payload.empty() ? nullptr : payload.data();

  DWORD_PTR send_result = 0;
  const LRESULT sent = ::SendMessageTimeoutW(
      target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds),
      SMTO_ABORTIFHUNG | SMTO_NORMAL, kSendMessageTimeoutMs, &send_result);
  return sent != 0;
}

}  // namespace inknotes
