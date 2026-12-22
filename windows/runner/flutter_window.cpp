#include "flutter_window.h"

#include <optional>
#include <atomic>
#include <future>
#include <thread>
#include <cstring>
#include <cmath>
#include <cassert>
#include <algorithm>
#include <cstdio>
#include <gdiplus.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <appmodel.h>
#include <wtsapi32.h>
#include <shobjidl_core.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Security.Authorization.AppCapabilityAccess.h>
#include <winrt/Windows.Services.Store.h>

#include "flutter/generated_plugin_registrant.h"
#include "shortcut_state.h"

namespace {
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> keys;

std::string HResultHex(int32_t value) {
  char buffer[11] = {};
  std::snprintf(buffer, sizeof(buffer), "0x%08lX",
                static_cast<unsigned long>(value));
  return buffer;
}

flutter::EncodableMap PackageDiagnostics() {
  flutter::EncodableMap details;
  UINT32 length = 0;
  const auto identity_status = GetCurrentPackageFullName(&length, nullptr);
  details[flutter::EncodableValue("package_identity_status_code")] =
      flutter::EncodableValue(static_cast<int64_t>(identity_status));
  if (identity_status == APPMODEL_ERROR_NO_PACKAGE) {
    details[flutter::EncodableValue("package_identity")] =
        flutter::EncodableValue("unpackaged");
    details[flutter::EncodableValue("package_status")] =
        flutter::EncodableValue("not_applicable");
  } else if (identity_status == ERROR_INSUFFICIENT_BUFFER) {
    details[flutter::EncodableValue("package_identity")] =
        flutter::EncodableValue("packaged");
    try {
      const auto status = winrt::Windows::ApplicationModel::Package::Current().Status();
      details[flutter::EncodableValue("package_status")] =
          flutter::EncodableValue(status.VerifyIsOK() ? "ok" : "not_ok");
    } catch (const winrt::hresult_error& error) {
      details[flutter::EncodableValue("package_status")] =
          flutter::EncodableValue("query_failed");
      details[flutter::EncodableValue("package_status_hresult")] =
          flutter::EncodableValue(HResultHex(error.code().value));
    }
  } else {
    details[flutter::EncodableValue("package_identity")] =
        flutter::EncodableValue("unknown");
    details[flutter::EncodableValue("package_status")] =
        flutter::EncodableValue("unknown");
  }
  return details;
}

const char* PermissionStatusName(
    winrt::Windows::Security::Authorization::AppCapabilityAccess::
        AppCapabilityAccessStatus status) {
  using winrt::Windows::Security::Authorization::AppCapabilityAccess::
      AppCapabilityAccessStatus;
  switch (status) {
    case AppCapabilityAccessStatus::DeniedBySystem:
      return "denied_by_system";
    case AppCapabilityAccessStatus::NotDeclaredByApp:
      return "not_declared_by_app";
    case AppCapabilityAccessStatus::DeniedByUser:
      return "denied_by_user";
    case AppCapabilityAccessStatus::UserPromptRequired:
      return "user_prompt_required";
    case AppCapabilityAccessStatus::Allowed:
      return "allowed";
  }
  return "unknown";
}

winrt::fire_and_forget RunStoreUpdate(
    HWND window, bool install,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  try {
    UINT32 length = 0;
    const auto status = GetCurrentPackageFullName(&length, nullptr);
    if (status == APPMODEL_ERROR_NO_PACKAGE) {
      result->Success();
      co_return;
    }
    if (status != ERROR_INSUFFICIENT_BUFFER) {
      winrt::check_hresult(HRESULT_FROM_WIN32(status));
    }
    const auto package = winrt::Windows::ApplicationModel::Package::Current();
    if (package.SignatureKind() !=
        winrt::Windows::ApplicationModel::PackageSignatureKind::Store) {
      result->Success();
      co_return;
    }

    const auto family = package.Id().FamilyName();
    const auto store = winrt::Windows::Services::Store::StoreContext::GetDefault();
    winrt::check_hresult(store.as<IInitializeWithWindow>()->Initialize(window));
    const auto updates = co_await store.GetAppAndOptionalStorePackageUpdatesAsync();
    if (!keys) co_return;
    using winrt::Windows::Services::Store::StorePackageUpdate;
    using winrt::Windows::Services::Store::StorePackageUpdateState;
    auto app_updates = winrt::single_threaded_vector<StorePackageUpdate>();
    for (const auto& update : updates) {
      if (update.Package().Id().FamilyName() == family) {
        if (!install) {
          result->Success(flutter::EncodableValue(winrt::to_string(family)));
          co_return;
        }
        app_updates.Append(update);
      }
    }
    if (app_updates.Size() == 0) {
      result->Success();
      co_return;
    }
    const auto outcome =
        co_await store.RequestDownloadAndInstallStorePackageUpdatesAsync(app_updates);
    if (!keys) co_return;
    switch (outcome.OverallState()) {
      case StorePackageUpdateState::Completed:
        result->Success(flutter::EncodableValue("completed"));
        break;
      case StorePackageUpdateState::Canceled:
        result->Success(flutter::EncodableValue("cancelled"));
        break;
      default:
        result->Error("store_update_install_failed");
    }
  } catch (const winrt::hresult_error&) {
    if (keys) result->Error(install ? "store_update_install_failed" : "store_update_check_failed");
  }
}

winrt::fire_and_forget RequestMicrophonePermission(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto details = PackageDiagnostics();
  try {
    using namespace winrt::Windows::Security::Authorization::AppCapabilityAccess;
    const auto status = co_await AppCapability::Create(L"microphone").RequestAccessAsync();
    if (keys) {
      details[flutter::EncodableValue("allowed")] = flutter::EncodableValue(
          status == AppCapabilityAccessStatus::Allowed);
      details[flutter::EncodableValue("permission_result")] =
          flutter::EncodableValue(PermissionStatusName(status));
      details[flutter::EncodableValue("permission_result_code")] =
          flutter::EncodableValue(static_cast<int32_t>(status));
      result->Success(flutter::EncodableValue(details));
    }
  } catch (const winrt::hresult_error& error) {
    if (keys) {
      details[flutter::EncodableValue("native_hresult")] =
          flutter::EncodableValue(HResultHex(error.code().value));
      details[flutter::EncodableValue("native_hresult_decimal")] =
          flutter::EncodableValue(static_cast<int64_t>(error.code().value));
      result->Error("microphone_permission_failed", "",
                    flutter::EncodableValue(details));
    }
  }
}

HWND key_window = nullptr;
HWND hud_window = nullptr;
std::wstring hud_text = L"Please wait before speaking...";
COLORREF hud_color = RGB(79, 70, 229);
bool hud_success = false;
bool hud_writing = false;
bool hud_preparing = false;
bool hud_listening = false;
double hud_level = 0;
bool hud_timer_running = false;
ULONG_PTR gdiplus_token = 0;
using shortcut::kAlt;
using shortcut::kCtrl;
using shortcut::kShift;
using shortcut::kSpace;
using shortcut::kWin;

// Posted by the keyboard thread to the main window; WPARAM is a shortcut::Signal.
constexpr UINT kShortcutMessage = WM_APP + 0x2D1;
// Posted to the keyboard thread. kConfigureMessage packs hold, translation and
// the hands-free virtual key into WPARAM. kResyncMessage reports lost events.
constexpr UINT kConfigureMessage = WM_APP + 0x2D2;
constexpr UINT kResyncMessage = WM_APP + 0x2D3;
// Unassigned virtual key that keeps a released Win or Alt from opening a menu.
constexpr WORD kMenuMaskKey = 0xE8;

// Shared between the UI and keyboard threads.
std::atomic<bool> recording{false};
std::atomic<bool> hud_capturing{false};  // The visible HUD shows "preparing".
std::atomic<bool> hook_installed{false};
std::atomic<bool> keys_consumed{false};

// Owned by the keyboard thread once it runs.
shortcut::State key_state;
unsigned hands_free_key = VK_SPACE;
UINT_PTR activation_timer = 0;

std::thread* keyboard_thread = nullptr;  // A pointer, so process exit cannot abort.
DWORD keyboard_thread_id = 0;
constexpr UINT_PTR kHudTimer = 103;
std::wstring previous_clipboard_text;
DWORD paste_clipboard_sequence = 0;
bool clipboard_was_empty = false;

// Physical modifier keys as Windows currently sees them, as a side mask.
unsigned ReadModifiers() {
  // Ordered like the modifier values of shortcut::Key.
  constexpr int keys_by_side[] = {VK_LCONTROL, VK_RCONTROL, VK_LWIN,   VK_RWIN,
                                  VK_LMENU,    VK_RMENU,    VK_LSHIFT, VK_RSHIFT};
  unsigned sides = 0;
  for (unsigned i = 0; i < 8; ++i) {
    if (GetAsyncKeyState(keys_by_side[i]) & 0x8000) sides |= 1u << i;
  }
  return sides;
}

shortcut::Key KeyFor(DWORD key) {
  switch (key) {
    case VK_CONTROL:
    case VK_LCONTROL: return shortcut::Key::kLCtrl;
    case VK_RCONTROL: return shortcut::Key::kRCtrl;
    case VK_LWIN: return shortcut::Key::kLWin;
    case VK_RWIN: return shortcut::Key::kRWin;
    case VK_MENU:
    case VK_LMENU: return shortcut::Key::kLAlt;
    case VK_RMENU: return shortcut::Key::kRAlt;
    case VK_SHIFT:
    case VK_LSHIFT: return shortcut::Key::kLShift;
    case VK_RSHIFT: return shortcut::Key::kRShift;
    case VK_ESCAPE: return shortcut::Key::kEscape;
    default:
      return key == hands_free_key ? shortcut::Key::kHandsFree
                                   : shortcut::Key::kOther;
  }
}

void ReleaseChordForTarget(unsigned chord, bool mask) {
  INPUT inputs[10]{};
  UINT count = 0;
  auto add = [&](WORD key, DWORD flags) {
    inputs[count].type = INPUT_KEYBOARD;
    inputs[count].ki.wVk = key;
    inputs[count].ki.dwFlags = flags;
    count++;
  };
  if (mask) {
    // Must precede the releases, while Win or Alt is still down.
    add(kMenuMaskKey, 0);
    add(kMenuMaskKey, KEYEVENTF_KEYUP);
  }
  const UINT mask_count = count;
  auto release = [&](unsigned bit, int left, int right) {
    if (!(chord & bit)) return;
    for (const auto key : {left, right}) {
      if (GetAsyncKeyState(key) & 0x8000) add(static_cast<WORD>(key), KEYEVENTF_KEYUP);
    }
  };
  release(kCtrl, VK_LCONTROL, VK_RCONTROL);
  release(kWin, VK_LWIN, VK_RWIN);
  release(kAlt, VK_LMENU, VK_RMENU);
  release(kShift, VK_LSHIFT, VK_RSHIFT);
  if (count > mask_count) SendInput(count, inputs, sizeof(INPUT));
}

bool ParseChord(const std::string& value, unsigned* result) {
  unsigned pressed = 0;
  size_t start = 0;
  while (start < value.size()) {
    const auto end = value.find('+', start);
    const auto part = value.substr(start, end == std::string::npos ? end : end - start);
    unsigned bit = part == "Ctrl" ? kCtrl : part == "Win" ? kWin :
                   part == "Alt" ? kAlt : part == "Shift" ? kShift :
                   part == "Space" ? kSpace : 0;
    if (!bit || (pressed & bit)) return false;
    pressed |= bit;
    if (end == std::string::npos) break;
    start = end + 1;
    if (start == value.size()) return false;
  }
  *result = pressed;
  return pressed != 0;
}

unsigned ParseHandsFreeKey(const std::string& value) {
  if (value == "Space") return VK_SPACE;
  if (value.size() == 1 && ((value[0] >= 'A' && value[0] <= 'Z') ||
                            (value[0] >= '0' && value[0] <= '9'))) return value[0];
  if (value.size() >= 2 && value[0] == 'F') {
    unsigned number = 0;
    for (size_t i = 1; i < value.size(); ++i) {
      if (value[i] < '0' || value[i] > '9') return 0;
      number = number * 10 + value[i] - '0';
      if (number > 12) return 0;
    }
    if (number >= 1 && value == "F" + std::to_string(number)) return VK_F1 + number - 1;
  }
  return 0;
}

constexpr bool HasVisibleTitleBar(const RECT& window, const RECT& work) {
  const LONG left = window.left > work.left ? window.left : work.left;
  const LONG right = window.right < work.right ? window.right : work.right;
  const LONG top = window.top > work.top ? window.top : work.top;
  const LONG title_bottom = window.top + 32;
  const LONG bottom = title_bottom < work.bottom ? title_bottom : work.bottom;
  return right - left >= 64 && bottom - top >= 24;
}

constexpr bool HasUsableWindowSize(const RECT& window) {
  return window.right - window.left >= 600 && window.bottom - window.top >= 400;
}

static_assert(HasVisibleTitleBar({100, 100, 900, 700}, {0, 0, 1920, 1080}));
static_assert(!HasVisibleTitleBar({2000, 100, 2800, 700}, {0, 0, 1920, 1080}));
static_assert(!HasVisibleTitleBar({100, -100, 900, 500}, {0, 0, 1920, 1080}));
static_assert(!HasUsableWindowSize({0, 0, 180, 45}));
static_assert(HasUsableWindowSize({0, 0, 900, 700}));

void EnsureWindowVisible() {
  RECT bounds;
  if (!GetWindowRect(key_window, &bounds)) return;
  HMONITOR monitor = MonitorFromWindow(key_window, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  if (!monitor || !GetMonitorInfoW(monitor, &info)) return;
  const LONG work_width = info.rcWork.right - info.rcWork.left;
  const LONG work_height = info.rcWork.bottom - info.rcWork.top;
  if (HasVisibleTitleBar(bounds, info.rcWork) &&
      (HasUsableWindowSize(bounds) || (work_width < 600 || work_height < 400))) return;
  const LONG width = (std::min)((std::max)(bounds.right - bounds.left, 600L), work_width);
  const LONG height = (std::min)((std::max)(bounds.bottom - bounds.top, 400L), work_height);
  SetWindowPos(key_window, nullptr, info.rcWork.left + (work_width - width) / 2,
               info.rcWork.top + (work_height - height) / 2, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

std::wstring Wide(const std::string& text) {
  if (text.empty()) return {};
  int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), size);
  return out;
}

bool WriteClipboardText(const std::wstring& text) {
  const auto bytes = (text.size() + 1) * sizeof(wchar_t);
  HGLOBAL data = GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (!data) return false;
  auto* output = GlobalLock(data);
  if (!output) {
    GlobalFree(data);
    return false;
  }
  std::memcpy(output, text.c_str(), bytes);
  GlobalUnlock(data);
  if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, data)) return true;
  GlobalFree(data);
  return false;
}

bool RestorePasteClipboard() {
  if (paste_clipboard_sequence &&
      GetClipboardSequenceNumber() == paste_clipboard_sequence) {
    if (!OpenClipboard(key_window)) return false;
    bool restored = true;
    if (GetClipboardSequenceNumber() == paste_clipboard_sequence) {
      restored = clipboard_was_empty ? EmptyClipboard()
                                     : WriteClipboardText(previous_clipboard_text);
    }
    CloseClipboard();
    if (!restored) return false;
  }
  paste_clipboard_sequence = 0;
  previous_clipboard_text.clear();
  return true;
}

bool PreparePasteClipboard(const std::wstring& text) {
  if (!RestorePasteClipboard() || !OpenClipboard(key_window)) return false;
  bool plain_text = true;
  UINT format = 0;
  while ((format = EnumClipboardFormats(format)) != 0) {
    if (format != CF_UNICODETEXT && format != CF_TEXT &&
        format != CF_OEMTEXT && format != CF_LOCALE) {
      plain_text = false;
      break;
    }
  }
  const bool empty = plain_text && CountClipboardFormats() == 0;
  HANDLE data = plain_text && !empty ? GetClipboardData(CF_UNICODETEXT) : nullptr;
  const auto* original = data ? static_cast<const wchar_t*>(GlobalLock(data)) : nullptr;
  if (original) {
    const auto size = GlobalSize(data) / sizeof(wchar_t);
    const auto* end = std::find(original, original + size, L'\0');
    if (end == original + size) {
      plain_text = false;
    } else {
      previous_clipboard_text.assign(original, end);
    }
    GlobalUnlock(data);
  }
  const bool prepared = plain_text && (empty || original) && WriteClipboardText(text);
  if (prepared) {
    paste_clipboard_sequence = GetClipboardSequenceNumber();
    clipboard_was_empty = empty;
  } else {
    previous_clipboard_text.clear();
  }
  CloseClipboard();
  return prepared;
}

LRESULT CALLBACK HudProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_ERASEBKGND) return 1;
  if (message == WM_TIMER && wparam == kHudTimer) {
    InvalidateRect(hwnd, nullptr, FALSE);
    return 0;
  }
  if (message == WM_PAINT) {
    PAINTSTRUCT paint;
    HDC window_dc = BeginPaint(hwnd, &paint);
    RECT bounds; GetClientRect(hwnd, &bounds);
    HDC buffer_dc = CreateCompatibleDC(window_dc);
    HBITMAP buffer = buffer_dc ? CreateCompatibleBitmap(window_dc, bounds.right, bounds.bottom) : nullptr;
    HGDIOBJ old_bitmap = buffer ? SelectObject(buffer_dc, buffer) : nullptr;
    HDC dc = buffer ? buffer_dc : window_dc;
    HBRUSH bg = CreateSolidBrush(RGB(248, 250, 252));
    FillRect(dc, &bounds, bg); DeleteObject(bg);
    const int cy = bounds.bottom / 2;
    HPEN border = CreatePen(PS_SOLID, 1, RGB(199, 210, 254));
    HGDIOBJ oldPen = SelectObject(dc, border);
    HGDIOBJ oldBrush = SelectObject(dc, GetStockObject(NULL_BRUSH));
    RoundRect(dc, 0, 0, bounds.right - 1, bounds.bottom - 1, 32, 32);
    SelectObject(dc, oldBrush); SelectObject(dc, oldPen); DeleteObject(border);
    HPEN iconPen = CreatePen(PS_SOLID, 3, hud_color);
    oldPen = SelectObject(dc, iconPen);
    if (hud_preparing || hud_writing) {
      const double angle = (GetTickCount64() % 960) * 6.283185307179586 / 960;
      if (gdiplus_token) {
        Gdiplus::Graphics graphics(dc);
        graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
        Gdiplus::Pen pen(Gdiplus::Color(GetRValue(hud_color), GetGValue(hud_color), GetBValue(hud_color)), 3.0f);
        pen.SetStartCap(Gdiplus::LineCapRound);
        pen.SetEndCap(Gdiplus::LineCapRound);
        graphics.DrawArc(&pen, 20.0f, static_cast<float>(cy - 10), 20.0f, 20.0f,
                         static_cast<float>((GetTickCount64() % 960) * 360.0 / 960), 270.0f);
      } else {
        Arc(dc, 20, cy - 10, 40, cy + 10,
            30 + static_cast<int>(10 * std::cos(angle)),
            cy + static_cast<int>(10 * std::sin(angle)),
            30 + static_cast<int>(10 * std::cos(angle + 1.5)),
            cy + static_cast<int>(10 * std::sin(angle + 1.5)));
      }
    } else if (hud_listening) {
      const int heights[] = {3, 6, 10, 6, 3};
      for (int i = 0; i < 5; ++i) {
        const int height = 1 + static_cast<int>(heights[i] * hud_level);
        MoveToEx(dc, 20 + i * 5, cy - height, nullptr);
        LineTo(dc, 20 + i * 5, cy + height);
      }
    } else if (hud_success) {
      MoveToEx(dc, 20, cy, nullptr); LineTo(dc, 26, cy + 6); LineTo(dc, 40, cy - 8);
    } else {
      MoveToEx(dc, 30, cy - 8, nullptr); LineTo(dc, 30, cy + 4);
      Ellipse(dc, 28, cy + 7, 32, cy + 11);
    }
    SelectObject(dc, oldPen); DeleteObject(iconPen);
    SetBkMode(dc, TRANSPARENT); SetTextColor(dc, RGB(15, 23, 42));
    HFONT font = CreateFontW(-16, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
                            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                            CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    HGDIOBJ oldFont = SelectObject(dc, font);
    RECT text = {55, 8, bounds.right - 16, bounds.bottom - 8};
    std::wstring display = hud_text;
    if (hud_listening) {
      auto fits = [&]() {
        SIZE size = {};
        return GetTextExtentPoint32W(dc, display.c_str(), static_cast<int>(display.size()), &size) &&
               size.cx <= text.right - text.left;
      };
      for (size_t start = 0; start < hud_text.size() && !fits();) {
        ++start;
        if (start < hud_text.size() && IS_LOW_SURROGATE(hud_text[start])) ++start;
        display = L"\x2026" + hud_text.substr(start);
      }
    }
    DrawTextW(dc, display.c_str(), -1, &text, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
    SelectObject(dc, oldFont); DeleteObject(font);
    if (buffer) {
      BitBlt(window_dc, 0, 0, bounds.right, bounds.bottom, buffer_dc, 0, 0, SRCCOPY);
      SelectObject(buffer_dc, old_bitmap);
      DeleteObject(buffer);
    }
    if (buffer_dc) DeleteDC(buffer_dc);
    EndPaint(hwnd, &paint); return 0;
  }
  if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  return DefWindowProc(hwnd, message, wparam, lparam);
}

bool CreateHud() {
  if (!gdiplus_token) {
    Gdiplus::GdiplusStartupInput input;
    Gdiplus::GdiplusStartup(&gdiplus_token, &input, nullptr);
  }
  WNDCLASSW wc = {}; wc.lpfnWndProc = HudProc;
  wc.hInstance = GetModuleHandle(nullptr); wc.lpszClassName = L"AiDictatorHud";
  if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
  hud_window = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT,
      wc.lpszClassName, L"Dictation status", WS_POPUP, 0, 0, 340, 64, nullptr, nullptr, wc.hInstance, nullptr);
  if (!hud_window) return false;
  SetLayeredWindowAttributes(hud_window, 0, 240, LWA_ALPHA);
  return true;
}

void ShowHud() {
  if (!hud_window && !CreateHud()) return;
  RECT work;
  MONITORINFO monitor_info = {sizeof(monitor_info)};
  HMONITOR monitor = MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
  if (monitor && GetMonitorInfoW(monitor, &monitor_info)) {
    work = monitor_info.rcWork;
  } else {
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  }
  HDC dc = GetDC(hud_window);
  HFONT font = CreateFontW(-16, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
                           DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                           CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
  HGDIOBJ oldFont = SelectObject(dc, font);
  RECT measured = {0, 0, 0, 0};
  DrawTextW(dc, hud_text.c_str(), -1, &measured, DT_SINGLELINE | DT_CALCRECT | DT_NOPREFIX);
  SelectObject(dc, oldFont); DeleteObject(font); ReleaseDC(hud_window, dc);
  const int width = (std::min)((std::min)((std::max)(340, static_cast<int>(measured.right + 71)), 560),
                               static_cast<int>(work.right - work.left));
  const int height = 64;
  SetWindowRgn(hud_window, CreateRoundRectRgn(0, 0, width + 1, height + 1, 32, 32), TRUE);
  SetWindowPos(hud_window, HWND_TOPMOST, work.left + (work.right - work.left - width) / 2,
               work.bottom - height - 32, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  InvalidateRect(hud_window, nullptr, FALSE);
}

void UpdateHudAnimation() {
  if (!hud_window) return;
  const bool animate = (hud_writing || hud_preparing) && IsWindowVisible(hud_window);
  if (animate && !hud_timer_running) {
    hud_timer_running = SetTimer(hud_window, kHudTimer, 16, nullptr) != 0;
  } else if (!animate && hud_timer_running) {
    KillTimer(hud_window, kHudTimer);
    hud_timer_running = false;
  }
}

void Emit(const char* event) {
  if (keys) keys->InvokeMethod(event, nullptr);
}

const char* SignalName(shortcut::Signal signal) {
  switch (signal) {
    case shortcut::Signal::kHoldStart: return "holdStart";
    case shortcut::Signal::kTranslationStart: return "translationStart";
    case shortcut::Signal::kSwitchTranslation: return "switchTranslation";
    case shortcut::Signal::kHoldStop: return "holdStop";
    case shortcut::Signal::kHandsFree: return "handsFree";
    case shortcut::Signal::kCancel: return "cancel";
    case shortcut::Signal::kNone: break;
  }
  return nullptr;
}

// Everything from here to StartKeyboardThread runs on the keyboard thread, which
// must not call Flutter APIs.
void Execute(const shortcut::Result& result) {
  keys_consumed = key_state.consumed_chord != 0 || key_state.swallowed_key;
  if (result.timer != shortcut::Timer::kKeep && activation_timer) {
    KillTimer(nullptr, activation_timer);
    activation_timer = 0;
  }
  if (result.timer == shortcut::Timer::kStart) {
    activation_timer = SetTimer(nullptr, 0, shortcut::kActivationDelayMs, nullptr);
  }
  if (result.release_chord) {
    ReleaseChordForTarget(result.release_chord, result.mask_release);
  }
  if (result.signal != shortcut::Signal::kNone) {
    PostMessageW(key_window, kShortcutMessage,
                 static_cast<WPARAM>(result.signal), 0);
  }
}

shortcut::Context KeyContext() {
  return {recording || hud_capturing, ReadModifiers()};
}

LRESULT CALLBACK KeyboardHook(int code, WPARAM message, LPARAM data) {
  if (code < 0) return CallNextHookEx(nullptr, code, message, data);
  auto* event = reinterpret_cast<KBDLLHOOKSTRUCT*>(data);
  if (event->flags & LLKHF_INJECTED) return CallNextHookEx(nullptr, code, message, data);
  const bool down = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
  const bool up = message == WM_KEYUP || message == WM_SYSKEYUP;
  if (!down && !up) return CallNextHookEx(nullptr, code, message, data);
  const auto result = shortcut::Step(
      key_state, {KeyFor(event->vkCode), down}, KeyContext());
  Execute(result);
  return result.swallow ? 1 : CallNextHookEx(nullptr, code, message, data);
}

// Focus and desktop changes are when key releases tend to go missing.
void CALLBACK ResyncOnWinEvent(HWINEVENTHOOK, DWORD event, HWND, LONG, LONG,
                               DWORD, DWORD) {
  Execute(shortcut::Resync(key_state, ReadModifiers(),
                           event == EVENT_SYSTEM_DESKTOPSWITCH));
}

// Low-level hooks are called through the installing thread's message loop, so a
// dedicated thread keeps typing responsive while the UI thread is busy.
void RunKeyboardThread(std::promise<DWORD> ready) {
  MSG message;
  // Create the message queue before anyone posts to it.
  PeekMessageW(&message, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
  Execute(shortcut::Resync(key_state, ReadModifiers(), true));
  HHOOK hook = SetWindowsHookExW(WH_KEYBOARD_LL, KeyboardHook,
                                 GetModuleHandleW(nullptr), 0);
  HWINEVENTHOOK foreground_hook = SetWinEventHook(
      EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr,
      ResyncOnWinEvent, 0, 0, WINEVENT_OUTOFCONTEXT);
  // Covers UAC prompts and the other secure desktop screens.
  HWINEVENTHOOK desktop_hook = SetWinEventHook(
      EVENT_SYSTEM_DESKTOPSWITCH, EVENT_SYSTEM_DESKTOPSWITCH, nullptr,
      ResyncOnWinEvent, 0, 0, WINEVENT_OUTOFCONTEXT);
  hook_installed = hook != nullptr;
  ready.set_value(GetCurrentThreadId());

  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    if (message.message == WM_TIMER && activation_timer &&
        message.wParam == activation_timer) {
      Execute(shortcut::OnTimer(key_state, KeyContext()));
    } else if (message.message == kResyncMessage) {
      Execute(shortcut::Resync(key_state, ReadModifiers(), true));
    } else if (message.message == kConfigureMessage) {
      hands_free_key = static_cast<unsigned>((message.wParam >> 16) & 0xFF);
      Execute(shortcut::Configure(
          key_state, static_cast<unsigned>(message.wParam & 0xFF),
          static_cast<unsigned>((message.wParam >> 8) & 0xFF), ReadModifiers()));
    } else {
      DispatchMessageW(&message);
    }
  }

  hook_installed = false;
  if (activation_timer) KillTimer(nullptr, activation_timer);
  activation_timer = 0;
  if (desktop_hook) UnhookWinEvent(desktop_hook);
  if (foreground_hook) UnhookWinEvent(foreground_hook);
  if (hook) UnhookWindowsHookEx(hook);
}

// Returns once the hook is installed (or has failed to install).
void StartKeyboardThread() {
  if (keyboard_thread) return;
  std::promise<DWORD> ready;
  auto thread_id = ready.get_future();
  keyboard_thread = new std::thread(RunKeyboardThread, std::move(ready));
  keyboard_thread_id = thread_id.get();
}

void StopKeyboardThread() {
  if (!keyboard_thread) return;
  PostThreadMessageW(keyboard_thread_id, WM_QUIT, 0, 0);
  keyboard_thread->join();
  delete keyboard_thread;
  keyboard_thread = nullptr;
  keyboard_thread_id = 0;
}

void ResyncKeyboard() {
  if (keyboard_thread) PostThreadMessageW(keyboard_thread_id, kResyncMessage, 0, 0);
}

void UpdateHudCapturing() {
  hud_capturing = hud_preparing && hud_window && IsWindowVisible(hud_window);
}
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {
  assert(ParseHandsFreeKey("Space") == VK_SPACE);
  assert(ParseHandsFreeKey("A") == 'A');
  assert(ParseHandsFreeKey("F12") == VK_F12);
  assert(ParseHandsFreeKey("F13") == 0);
  assert(ParseHandsFreeKey("F01") == 0);
}

FlutterWindow::~FlutterWindow() { StopKeyboardThread(); }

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  key_window = GetHandle();
  keys = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "ai_voice_dictator/keys",
      &flutter::StandardMethodCodec::GetInstance());
  keys->SetMethodCallHandler([window = GetHandle()](const auto& call, auto result) {
    if (call.method_name() == "requestMicrophonePermission") {
      RequestMicrophonePermission(std::move(result));
    } else if (call.method_name() == "checkStoreUpdate" || call.method_name() == "installStoreUpdate") {
      RunStoreUpdate(window, call.method_name() == "installStoreUpdate", std::move(result));
    } else if (call.method_name() == "setRecording") {
      const auto* value = std::get_if<bool>(call.arguments());
      recording = value && *value;
      result->Success();
    } else if (call.method_name() == "preparePasteClipboard") {
      const auto* text = std::get_if<std::string>(call.arguments());
      result->Success(flutter::EncodableValue(text && PreparePasteClipboard(Wide(*text))));
    } else if (call.method_name() == "restorePasteClipboard") {
      result->Success(flutter::EncodableValue(RestorePasteClipboard()));
    } else if (call.method_name() == "available") {
      result->Success(flutter::EncodableValue(hook_installed.load()));
    } else if (call.method_name() == "configureShortcuts") {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      auto read = [args](const char* name, unsigned* chord) {
        if (!args) return false;
        auto entry = args->find(flutter::EncodableValue(name));
        if (entry == args->end()) return false;
        auto value = std::get_if<std::string>(&entry->second);
        return value && ParseChord(*value, chord);
      };
      unsigned hold = 0, translation = 0, hands_free = 0, new_key = 0;
      if (args) {
        auto entry = args->find(flutter::EncodableValue("handsFree"));
        if (entry != args->end()) {
          if (const auto* value = std::get_if<std::string>(&entry->second)) {
            const auto split = value->rfind('+');
            if (split != std::string::npos && ParseChord(value->substr(0, split), &hands_free)) {
              new_key = ParseHandsFreeKey(value->substr(split + 1));
            }
          }
        }
      }
      if (recording || keys_consumed || !read("hold", &hold) || !read("translation", &translation) ||
          !new_key || (hold & kSpace) ||
          (hold & (hold - 1)) == 0 || translation == hold ||
          (translation & hold) != hold || (translation & kSpace) ||
          hands_free != hold) {
        result->Error("invalid_shortcut", "Shortcuts must use distinct supported combinations.");
      } else {
        PostThreadMessageW(keyboard_thread_id, kConfigureMessage,
                           static_cast<WPARAM>(hold | (translation << 8) | (new_key << 16)), 0);
        result->Success(flutter::EncodableValue(true));
      }
    } else if (call.method_name() == "ensureWindowVisible") {
      EnsureWindowVisible(); result->Success();
    } else if (call.method_name() == "showHud") {
      ShowHud(); UpdateHudAnimation(); UpdateHudCapturing(); result->Success();
    } else if (call.method_name() == "hideHud") {
      if (hud_window) { KillTimer(hud_window, kHudTimer); hud_timer_running = false; ShowWindow(hud_window, SW_HIDE); }
      recording = false;  // Never keep capturing Escape without a HUD.
      UpdateHudCapturing();
      result->Success();
    } else if (call.method_name() == "updateHudLevel") {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      if (args) {
        const auto level = args->find(flutter::EncodableValue("level"));
        const double* value = level == args->end() ? nullptr : std::get_if<double>(&level->second);
        if (value && std::isfinite(*value) && hud_listening) {
          hud_level = (std::clamp)(*value, 0.0, 1.0);
          if (hud_window) InvalidateRect(hud_window, nullptr, FALSE);
        }
      }
      result->Success();
    } else if (call.method_name() == "updateHud") {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      if (args) {
        const auto state = args->find(flutter::EncodableValue("state"));
        const auto message = args->find(flutter::EncodableValue("message"));
        const auto seconds = args->find(flutter::EncodableValue("seconds"));
        const std::string* s = state == args->end() ? nullptr : std::get_if<std::string>(&state->second);
        const std::string* m = message == args->end() ? nullptr : std::get_if<std::string>(&message->second);
        const int32_t* n = seconds == args->end() ? nullptr : std::get_if<int32_t>(&seconds->second);
        hud_preparing = s && *s == "preparing";
        hud_listening = s && *s == "listening";
        if (!hud_listening) hud_level = 0;
        hud_success = s && *s == "success";
        hud_writing = s && *s == "writing";
        if (s && *s == "preparing") {
          hud_text = m && !m->empty() ? Wide(*m) : L"Please wait before speaking\x2026"; hud_color = RGB(79, 70, 229);
        } else if (s && *s == "listening") {
          hud_text = m && !m->empty() ? Wide(*m) : L"Speak now  " + std::to_wstring(n ? *n / 60 : 0) + L":" + ((n && *n % 60 >= 10) ? L"" : L"0") + std::to_wstring(n ? *n % 60 : 0);
          hud_color = RGB(79, 70, 229);
        } else if (s && *s == "writing") { hud_text = m && !m->empty() ? Wide(*m) : L"Turning speech into text\x2026"; hud_color = RGB(79, 70, 229); }
        else if (s && *s == "success") { hud_text = m && !m->empty() ? Wide(*m) : L"Done"; hud_color = RGB(16, 185, 129); }
        else if (s && *s == "error") { hud_text = m && !m->empty() ? Wide(*m) : L"Error occurred"; hud_color = RGB(245, 158, 11); }
        UpdateHudAnimation();
        if (hud_window && IsWindowVisible(hud_window)) ShowHud();
        UpdateHudCapturing();
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  StartKeyboardThread();
  WTSRegisterSessionNotification(key_window, NOTIFY_FOR_THIS_SESSION);

  // The Dart side shows the window only for settings or the inactive HUD.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RestorePasteClipboard();
  WTSUnRegisterSessionNotification(key_window);
  StopKeyboardThread();
  if (hud_window) { KillTimer(hud_window, kHudTimer); DestroyWindow(hud_window); }
  hud_window = nullptr;
  if (gdiplus_token) Gdiplus::GdiplusShutdown(gdiplus_token);
  gdiplus_token = 0;
  keys.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kShortcutMessage) {
    if (const char* name = SignalName(static_cast<shortcut::Signal>(wparam))) {
      Emit(name);
    }
    return 0;
  }
  // Observed before plugins, which may consume these messages.
  if (message == WM_WTSSESSION_CHANGE ||
      (message == WM_POWERBROADCAST && wparam == PBT_APMRESUMEAUTOMATIC)) {
    ResyncKeyboard();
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
