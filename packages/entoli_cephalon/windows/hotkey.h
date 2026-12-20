#ifndef ENTOLI_CEPHALON_HOTKEY_H_
#define ENTOLI_CEPHALON_HOTKEY_H_

#include <windows.h>

#include <functional>
#include <optional>
#include <string>

#include "cephalon_api.g.h"

namespace entoli_cephalon {

// A system-wide shortcut through RegisterHotKey, on a message-only window
// of the plugin's own. A press also lets the process take the foreground.
class Hotkey {
 public:
  explicit Hotkey(std::function<void()> pressed);
  ~Hotkey();

  Hotkey(const Hotkey&) = delete;
  Hotkey& operator=(const Hotkey&) = delete;

  // Written like `ctrl+alt+space`; replaces any shortcut already held.
  std::optional<FlutterError> Register(const std::string& shortcut);
  std::optional<FlutterError> Unregister();

 private:
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam);

  std::function<void()> pressed_;
  HWND window_ = nullptr;
  // Zero while no shortcut is registered.
  int current_id_ = 0;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_HOTKEY_H_
