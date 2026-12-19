#include "hotkey.h"

#include "keys.h"
#include "win_util.h"

namespace entoli_cephalon {
namespace {

constexpr wchar_t kClass[] = L"EntoliCephalonHotkey";
constexpr int kId = 1;

}  // namespace

Hotkey::Hotkey(std::function<void()> pressed) : pressed_(std::move(pressed)) {
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = WndProc;
  window_class.hInstance = ModuleInstance();
  window_class.lpszClassName = kClass;
  RegisterClassExW(&window_class);
  window_ = CreateWindowExW(0, kClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                            nullptr, ModuleInstance(), this);
}

Hotkey::~Hotkey() {
  Unregister();
  if (window_) DestroyWindow(window_);
}

std::optional<FlutterError> Hotkey::Register(const std::string& shortcut) {
  const auto chord = ParseChord(shortcut);
  if (!chord) {
    return FlutterError("invalid", "Unknown shortcut: " + shortcut);
  }
  Unregister();
  if (!window_) return FlutterError("hotkey", "No window for the shortcut");
  if (!RegisterHotKey(window_, kId, HotkeyModifiers(*chord) | MOD_NOREPEAT,
                      chord->key)) {
    if (GetLastError() == ERROR_HOTKEY_ALREADY_REGISTERED) {
      return FlutterError("taken", "Another app holds " + shortcut);
    }
    return FlutterError("hotkey", "Could not register " + shortcut);
  }
  registered_ = true;
  return std::nullopt;
}

std::optional<FlutterError> Hotkey::Unregister() {
  if (registered_) UnregisterHotKey(window_, kId);
  registered_ = false;
  return std::nullopt;
}

LRESULT CALLBACK Hotkey::WndProc(HWND window, UINT message, WPARAM wparam,
                                 LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  } else if (message == WM_HOTKEY && wparam == static_cast<WPARAM>(kId)) {
    auto* self =
        reinterpret_cast<Hotkey*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self && self->pressed_) self->pressed_();
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace entoli_cephalon
