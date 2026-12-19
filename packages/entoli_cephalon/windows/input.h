#ifndef ENTOLI_CEPHALON_INPUT_H_
#define ENTOLI_CEPHALON_INPUT_H_

#include <windows.h>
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

 private:
  struct HeldButton {
    bool real;
    HWND window;
    POINT at;
  };
  struct HeldKey {
    bool real;
    HWND window;
    std::vector<WORD> keys;  // Modifiers first.
  };

  bool ViaAccessibility(const CephalonAction& action);
  bool Press(POINT at);
  bool Insert(const std::wstring& text, const POINT* at);
  IUIAutomation* Automation();

  // [chord] is the parsed key of a key action, else null.
  // Answers false where there is nothing to send to.
  bool Targeted(const CephalonAction& action, const Chord* chord);
  std::optional<FlutterError> Real(const CephalonAction& action,
                                   const Chord* chord);
  // Whether [action] moves or lets go of a button or key held the real way.
  bool ContinuesRealPress(const CephalonAction& action,
                          const Chord* chord) const;

  void PostPointer(const CephalonAction& action, HWND window, POINT at);
  void SendPointer(const CephalonAction& action, POINT at);
  // The window keys go to: the one under [at], or the last other app's.
  HWND KeyWindow(const POINT* at) const;
  void ScheduleHome();
  void GoHome();

  static void CALLBACK OnForeground(HWINEVENTHOOK hook, DWORD event, HWND window,
                                    LONG object, LONG child, DWORD thread,
                                    DWORD time);

  Timers* timers_;
  Microsoft::WRL::ComPtr<IUIAutomation> automation_;
  bool automation_tried_ = false;
  std::map<CephalonButton, HeldButton> held_buttons_;
  std::vector<HeldKey> held_keys_;
  std::optional<POINT> home_;
  HWINEVENTHOOK hook_ = nullptr;
  HWND last_app_ = nullptr;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_INPUT_H_
