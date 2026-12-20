#ifndef ENTOLI_CEPHALON_INPUT_H_
#define ENTOLI_CEPHALON_INPUT_H_

#include <windows.h>
// Left out of windows.h by WIN32_LEAN_AND_MEAN, and uiautomation.h needs it.
#include <ole2.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <map>
#include <optional>
#include <string>
#include <vector>

#include "cephalon_api.g.h"
#include "keys.h"
#include "timers.h"

namespace entoli_cephalon {

// One action, normalised once: its kind, point, defaults and parsed key.
struct InputOperation {
  CephalonActionKind kind = CephalonActionKind::kMove;
  std::optional<POINT> at;
  std::optional<Chord> chord;
  CephalonButton button = CephalonButton::kLeft;
  bool down = true;
  bool hold = false;
  int64_t count = 1;
  int64_t dy = 0;
  int64_t dx = 0;
  std::wstring text;

  bool keyboard() const {
    return kind == CephalonActionKind::kKey ||
           kind == CephalonActionKind::kText;
  }
  bool pointer() const { return !keyboard(); }

  // Parses [action], completing its defaults and validating what it needs.
  static ErrorOr<InputOperation> Parse(const CephalonAction& action);
};

// The keys and buttons Cephalon holds down, where each went, and where the
// user's pointer was before a real button went down and stayed down.
class HeldInput {
 public:
  struct Button {
    bool real;
    HWND window;
    POINT at;
  };
  struct Key {
    bool real;
    HWND window;
    std::vector<WORD> keys;  // Modifiers first.
  };

  // Whether [op] moves or lets go of a button held the real way.
  bool ContinuesRealPress(const InputOperation& op) const;
  bool HoldsRealButton() const;

  void SetButton(CephalonButton button, Button held) {
    buttons_[button] = held;
  }
  void RemoveButton(CephalonButton button) { buttons_.erase(button); }
  std::optional<Button> TakeButton(CephalonButton button);
  // The buttons held the real way, or the posted ones, now at [at].
  void MoveButtons(bool real, POINT at);
  const std::map<CephalonButton, Button>& buttons() const { return buttons_; }
  void ClearButtons() { buttons_.clear(); }

  void AddKey(Key key) { keys_.push_back(std::move(key)); }
  const std::vector<Key>& keys() const { return keys_; }
  void ClearKeys() { keys_.clear(); }
  // The modifiers held, as a posted mouse message names them.
  WPARAM ModifierFlags() const;

  void RememberHome();
  std::optional<POINT> TakeHome();

 private:
  std::map<CephalonButton, Button> buttons_;
  std::vector<Key> keys_;
  std::optional<POINT> home_;
};

// Runs actions by the first allowed path that can: UI Automation, then
// messages posted to the window under the point (which leave the user's
// pointer alone), then SendInput, with the pointer put back afterwards.
// Nothing is ever sent to this process's own windows.
class Input {
 public:
  explicit Input(Timers* timers);
  ~Input();

  Input(const Input&) = delete;
  Input& operator=(const Input&) = delete;

  ErrorOr<CephalonPath> Act(const CephalonAction& action,
                            const std::vector<CephalonPath>& allowed);
  void ReleaseAll();

  // The control at [at], or the nearest around it with a name, and its
  // window, which names its app.
  std::optional<std::string> Describe(POINT at);

 private:
  bool ViaAccessibility(const InputOperation& op);
  bool Press(POINT at);
  bool Insert(const std::wstring& text, const POINT* at);
  IUIAutomation* Automation();

  // Answers false where there is nothing to send to or the post failed.
  bool Targeted(const InputOperation& op);
  std::optional<FlutterError> Real(const InputOperation& op);

  bool PostPointer(const InputOperation& op, HWND window, POINT at);
  bool SendPointer(const InputOperation& op, POINT at);
  void ReleaseHeldButton(CephalonButton button);
  // The window keys go to: the one under [at], or the last other app's.
  HWND KeyWindow(const POINT* at) const;
  void ScheduleHome();
  void GoHome();

  static void CALLBACK OnForeground(HWINEVENTHOOK hook, DWORD event, HWND window,
                                    LONG object, LONG child, DWORD thread,
                                    DWORD time);

  // One Input per process: the WinEvent hook has no context pointer.
  static Input* active_;
  Timers* timers_;
  Microsoft::WRL::ComPtr<IUIAutomation> automation_;
  bool automation_tried_ = false;
  HeldInput held_;
  HWINEVENTHOOK hook_ = nullptr;
  HWND last_app_ = nullptr;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_INPUT_H_
