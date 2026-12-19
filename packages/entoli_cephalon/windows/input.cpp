#include "input.h"

#include <dwmapi.h>
#include <oleauto.h>

#include <algorithm>
#include <climits>
#include <iterator>
#include <string>

#include "displays.h"
#include "keys.h"
#include "win_util.h"

namespace entoli_cephalon {
namespace {

using Microsoft::WRL::ComPtr;

constexpr UINT_PTR kHomeTimer = 3;
constexpr UINT kHomeDelayMs = 50;
constexpr DWORD kAutomationTimeoutMs = 2000;
// Set on every event sent, so Cephalon's can be told from the user's.
constexpr ULONG_PTR kMarker = static_cast<ULONG_PTR>(0x4365706861);

Input* g_instance = nullptr;

FlutterError Invalid(const std::string& what) {
  return FlutterError("invalid", what);
}

FlutterError OwnWindow() {
  return FlutterError("ownWindow", "Only Entoli's own window is there");
}

std::optional<POINT> PointOf(const CephalonAction& action) {
  if (!action.x() || !action.y()) return std::nullopt;
  return ToPixels(*action.x(), *action.y());
}

LPARAM ClientParam(HWND window, POINT screen) {
  POINT client = screen;
  ScreenToClient(window, &client);
  return MAKELPARAM(static_cast<short>(client.x), static_cast<short>(client.y));
}

UINT DownMessage(CephalonButton button) {
  switch (button) {
    case CephalonButton::kRight:
      return WM_RBUTTONDOWN;
    case CephalonButton::kMiddle:
      return WM_MBUTTONDOWN;
    default:
      return WM_LBUTTONDOWN;
  }
}

// The button's up and double-click messages follow its down one.
UINT UpMessage(CephalonButton button) { return DownMessage(button) + 1; }
UINT DoubleMessage(CephalonButton button) { return DownMessage(button) + 2; }

WPARAM ButtonFlag(CephalonButton button) {
  switch (button) {
    case CephalonButton::kRight:
      return MK_RBUTTON;
    case CephalonButton::kMiddle:
      return MK_MBUTTON;
    default:
      return MK_LBUTTON;
  }
}

DWORD SendFlag(CephalonButton button, bool down) {
  switch (button) {
    case CephalonButton::kRight:
      return down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP;
    case CephalonButton::kMiddle:
      return down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP;
    default:
      return down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
  }
}

bool Cloaked(HWND window) {
  DWORD cloaked = 0;
  return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked,
                                         sizeof(cloaked))) &&
         cloaked != 0;
}

struct Search {
  POINT at;
  HWND found;
};

BOOL CALLBACK FindTop(HWND window, LPARAM data) {
  auto* search = reinterpret_cast<Search*>(data);
  if (!IsWindowVisible(window) || IsIconic(window) || Cloaked(window) ||
      IsOwnWindow(window)) {
    return TRUE;
  }
  const LONG_PTR ex_style = GetWindowLongPtrW(window, GWL_EXSTYLE);
  if (ex_style & WS_EX_TRANSPARENT) return TRUE;
  if (ex_style & WS_EX_LAYERED) {
    BYTE alpha = 255;
    DWORD flags = 0;
    if (GetLayeredWindowAttributes(window, nullptr, &alpha, &flags) &&
        (flags & LWA_ALPHA) && alpha < 13) {
      return TRUE;
    }
  }
  RECT rect;
  if (!GetWindowRect(window, &rect) || !PtInRect(&rect, search->at)) {
    return TRUE;
  }
  search->found = window;
  return FALSE;
}

// The deepest window under [at] that is not ours, front to back, so an
// Entoli window on top is looked through rather than hit.
HWND WindowAt(POINT at) {
  Search search{at, nullptr};
  EnumWindows(FindTop, reinterpret_cast<LPARAM>(&search));
  HWND current = search.found;
  while (current) {
    POINT client = at;
    ScreenToClient(current, &client);
    HWND child = ChildWindowFromPointEx(
        current, client, CWP_SKIPINVISIBLE | CWP_SKIPTRANSPARENT);
    if (!child || child == current) break;
    current = child;
  }
  return current;
}

bool OverOwnWindow(POINT at) {
  HWND top = WindowFromPoint(at);
  return top && IsOwnWindow(top);
}

bool ForeignForeground() {
  HWND front = GetForegroundWindow();
  return front && !IsOwnWindow(front);
}

// Wheel notches as a wheel delta, kept inside a short.
int WheelDelta(int64_t notches) {
  constexpr int64_t kMost = SHRT_MAX / WHEEL_DELTA;
  return static_cast<int>(std::clamp(notches, -kMost, kMost)) * WHEEL_DELTA;
}

// The focused control of [window]'s thread, where keys are read.
HWND FocusOf(HWND window) {
  GUITHREADINFO info{};
  info.cbSize = sizeof(info);
  const DWORD thread = GetWindowThreadProcessId(window, nullptr);
  if (GetGUIThreadInfo(thread, &info) && info.hwndFocus &&
      !IsOwnWindow(info.hwndFocus)) {
    return info.hwndFocus;
  }
  return window;
}

LPARAM KeyParam(WORD key, bool down) {
  LPARAM param =
      1 | (static_cast<LPARAM>(MapVirtualKeyW(key, MAPVK_VK_TO_VSC)) << 16);
  if (IsExtendedKey(key)) param |= 1 << 24;
  if (!down) param |= static_cast<LPARAM>(0xC0000000);
  return param;
}

INPUT KeyInput(WORD key, bool down) {
  INPUT input{};
  input.type = INPUT_KEYBOARD;
  input.ki.wVk = key;
  input.ki.wScan = static_cast<WORD>(MapVirtualKeyW(key, MAPVK_VK_TO_VSC));
  input.ki.dwFlags = (down ? 0 : KEYEVENTF_KEYUP) |
                     (IsExtendedKey(key) ? KEYEVENTF_EXTENDEDKEY : 0);
  input.ki.dwExtraInfo = kMarker;
  return input;
}

INPUT CharInput(wchar_t unit, bool down) {
  INPUT input{};
  input.type = INPUT_KEYBOARD;
  input.ki.wScan = unit;
  input.ki.dwFlags = KEYEVENTF_UNICODE | (down ? 0 : KEYEVENTF_KEYUP);
  input.ki.dwExtraInfo = kMarker;
  return input;
}

INPUT MouseInput(DWORD flags, LONG data = 0) {
  INPUT input{};
  input.type = INPUT_MOUSE;
  input.mi.dwFlags = flags;
  input.mi.mouseData = static_cast<DWORD>(data);
  input.mi.dwExtraInfo = kMarker;
  return input;
}

void Send(std::vector<INPUT> inputs) {
  if (inputs.empty()) return;
  SendInput(static_cast<UINT>(inputs.size()), inputs.data(), sizeof(INPUT));
}

void SendMoveTo(POINT at) {
  const int left = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const int top = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int width = std::max(2, GetSystemMetrics(SM_CXVIRTUALSCREEN));
  const int height = std::max(2, GetSystemMetrics(SM_CYVIRTUALSCREEN));
  INPUT input = MouseInput(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE |
                           MOUSEEVENTF_VIRTUALDESK);
  input.mi.dx = MulDiv(at.x - left, 65535, width - 1);
  input.mi.dy = MulDiv(at.y - top, 65535, height - 1);
  Send({input});
}

}  // namespace

Input::Input(Timers* timers) : timers_(timers) {
  g_instance = this;
  HWND front = GetForegroundWindow();
  if (front && !IsOwnWindow(front)) last_app_ = front;
  hook_ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                          nullptr, OnForeground, 0, 0, WINEVENT_OUTOFCONTEXT);
}

Input::~Input() {
  ReleaseAll();
  timers_->Stop(kHomeTimer);
  if (hook_) UnhookWinEvent(hook_);
  if (g_instance == this) g_instance = nullptr;
}

void CALLBACK Input::OnForeground(HWINEVENTHOOK, DWORD, HWND window, LONG,
                                  LONG, DWORD, DWORD) {
  if (g_instance && window && !IsOwnWindow(window)) {
    g_instance->last_app_ = window;
  }
}

ErrorOr<CephalonPath> Input::Act(const CephalonAction& action,
                                 const std::vector<CephalonPath>& allowed) {
  const auto allows = [&](CephalonPath path) {
    return std::find(allowed.begin(), allowed.end(), path) != allowed.end();
  };
  const bool pointer = action.kind() != CephalonActionKind::kKey &&
                       action.kind() != CephalonActionKind::kText;
  const auto at = PointOf(action);
  if (pointer && !at) return Invalid("The action needs a point");
  std::optional<Chord> chord;
  if (action.kind() == CephalonActionKind::kKey) {
    if (action.key()) chord = ParseChord(*action.key());
    if (!chord) {
      return Invalid("Unknown key " + (action.key() ? *action.key() : ""));
    }
  }
  const Chord* parsed = chord ? &*chord : nullptr;

  // A press made the real way is moved and let go of the real way too.
  const bool real_press = ContinuesRealPress(action, parsed);
  if (!real_press) {
    if (allows(CephalonPath::kAccessibility) && ViaAccessibility(action)) {
      return CephalonPath::kAccessibility;
    }
    if (allows(CephalonPath::kTargeted) && Targeted(action, parsed)) {
      return CephalonPath::kTargeted;
    }
    // Only Entoli is there: nothing else to reach, by any path.
    if (pointer && !WindowAt(*at) && OverOwnWindow(*at)) return OwnWindow();
  }
  if (!allows(CephalonPath::kRealPointer)) {
    return FlutterError("needsRealPointer",
                        "Only the real pointer would do this");
  }
  // The real pointer clicks whatever is on top, which may be the bar.
  if (pointer && OverOwnWindow(*at)) return OwnWindow();
  if (auto error = Real(action, parsed)) return *error;
  return CephalonPath::kRealPointer;
}

bool Input::ContinuesRealPress(const CephalonAction& action,
                               const Chord* chord) const {
  const bool up = action.down() && !*action.down();
  switch (action.kind()) {
    case CephalonActionKind::kMove:
      return std::any_of(
          held_buttons_.begin(), held_buttons_.end(),
          [](const auto& entry) { return entry.second.real; });
    case CephalonActionKind::kButton: {
      const auto held = held_buttons_.find(
          action.button() ? *action.button() : CephalonButton::kLeft);
      return up && held != held_buttons_.end() && held->second.real;
    }
    case CephalonActionKind::kKey:
      return up && std::any_of(held_keys_.begin(), held_keys_.end(),
                               [&](const HeldKey& held) {
                                 return held.real &&
                                        held.keys.back() == chord->key;
                               });
    default:
      return false;
  }
}

void Input::ReleaseAll() {
  for (auto key = held_keys_.rbegin(); key != held_keys_.rend(); ++key) {
    for (auto code = key->keys.rbegin(); code != key->keys.rend(); ++code) {
      if (key->real) {
        Send({KeyInput(*code, false)});
      } else if (IsWindow(key->window)) {
        PostMessageW(key->window, WM_KEYUP, *code, KeyParam(*code, false));
      }
    }
  }
  held_keys_.clear();
  for (const auto& [button, held] : held_buttons_) {
    if (held.real) {
      Send({MouseInput(SendFlag(button, false))});
    } else if (IsWindow(held.window)) {
      PostMessageW(held.window, UpMessage(button), 0,
                   ClientParam(held.window, held.at));
    }
  }
  held_buttons_.clear();
  GoHome();
}

// Accessibility

IUIAutomation* Input::Automation() {
  if (!automation_tried_) {
    automation_tried_ = true;
    if (FAILED(CoCreateInstance(__uuidof(CUIAutomation8), nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&automation_)))) {
      CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
                       IID_PPV_ARGS(&automation_));
    }
    // A hung app would otherwise hold the platform thread for 20 s.
    ComPtr<IUIAutomation2> timed;
    if (automation_ && SUCCEEDED(automation_.As(&timed))) {
      timed->put_ConnectionTimeout(kAutomationTimeoutMs);
      timed->put_TransactionTimeout(kAutomationTimeoutMs);
    }
  }
  return automation_.Get();
}

bool Input::ViaAccessibility(const CephalonAction& action) {
  switch (action.kind()) {
    case CephalonActionKind::kClick: {
      const bool left =
          !action.button() || *action.button() == CephalonButton::kLeft;
      const bool single = !action.count() || *action.count() == 1;
      if (!left || !single) return false;
      return Press(*PointOf(action));
    }
    case CephalonActionKind::kText: {
      const auto at = PointOf(action);
      return Insert(Widen(action.text() ? *action.text() : ""),
                    at ? &*at : nullptr);
    }
    default:
      return false;
  }
}

// UIA never looks into Entoli's own windows: they are not the model's to
// use, and a client querying its own UI thread can hang on it.
bool Input::Press(POINT at) {
  if (OverOwnWindow(at)) return false;
  IUIAutomation* automation = Automation();
  if (!automation) return false;
  ComPtr<IUIAutomationElement> element;
  if (FAILED(automation->ElementFromPoint(at, &element)) || !element) {
    return false;
  }
  ComPtr<IUIAutomationTreeWalker> walker;
  automation->get_ControlViewWalker(&walker);
  // A click on a control's label or icon goes up to the control.
  for (int depth = 0; element && depth < 3; ++depth) {
    int pid = 0;
    BOOL enabled = FALSE;
    element->get_CurrentProcessId(&pid);
    if (static_cast<DWORD>(pid) == GetCurrentProcessId()) return false;
    element->get_CurrentIsEnabled(&enabled);
    if (enabled) {
      ComPtr<IUIAutomationInvokePattern> invoke;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_InvokePatternId,
                                                 IID_PPV_ARGS(&invoke))) &&
          invoke && SUCCEEDED(invoke->Invoke())) {
        return true;
      }
      ComPtr<IUIAutomationTogglePattern> toggle;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_TogglePatternId,
                                                 IID_PPV_ARGS(&toggle))) &&
          toggle && SUCCEEDED(toggle->Toggle())) {
        return true;
      }
      ComPtr<IUIAutomationSelectionItemPattern> select;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_SelectionItemPatternId,
                                                 IID_PPV_ARGS(&select))) &&
          select && SUCCEEDED(select->Select())) {
        return true;
      }
    }
    if (!walker) return false;
    ComPtr<IUIAutomationElement> parent;
    if (FAILED(walker->GetParentElement(element.Get(), &parent))) return false;
    element = parent;
  }
  return false;
}

// The Value pattern replaces a field's whole value, so only an empty
// field is filled this way; anything else is typed.
bool Input::Insert(const std::wstring& text, const POINT* at) {
  if (at ? OverOwnWindow(*at) : !ForeignForeground()) return false;
  IUIAutomation* automation = Automation();
  if (!automation || text.empty()) return false;
  ComPtr<IUIAutomationElement> element;
  if (at) {
    automation->ElementFromPoint(*at, &element);
  } else {
    automation->GetFocusedElement(&element);
  }
  if (!element) return false;
  int pid = 0;
  BOOL password = FALSE;
  element->get_CurrentProcessId(&pid);
  element->get_CurrentIsPassword(&password);
  if (static_cast<DWORD>(pid) == GetCurrentProcessId() || password) {
    return false;
  }
  ComPtr<IUIAutomationValuePattern> value;
  if (FAILED(element->GetCurrentPatternAs(UIA_ValuePatternId,
                                          IID_PPV_ARGS(&value))) ||
      !value) {
    return false;
  }
  BOOL read_only = TRUE;
  value->get_CurrentIsReadOnly(&read_only);
  BSTR before = nullptr;
  value->get_CurrentValue(&before);
  const bool empty = !before || SysStringLen(before) == 0;
  SysFreeString(before);
  if (read_only || !empty) return false;

  BSTR wanted = SysAllocStringLen(text.data(), static_cast<UINT>(text.size()));
  const bool set = SUCCEEDED(value->SetValue(wanted));
  SysFreeString(wanted);
  if (!set) return false;
  // Some controls report success and change nothing.
  BSTR after = nullptr;
  value->get_CurrentValue(&after);
  const bool landed = after && text == std::wstring(after, SysStringLen(after));
  SysFreeString(after);
  return landed;
}

// Targeted

bool Input::Targeted(const CephalonAction& action, const Chord* chord) {
  const auto at = PointOf(action);
  switch (action.kind()) {
    case CephalonActionKind::kKey: {
      // A posted message cannot hold a modifier down for the app to read.
      if (!chord->modifiers.empty() || IsModifier(chord->key)) return false;
      HWND window = KeyWindow(at ? &*at : nullptr);
      if (!window) return false;
      window = FocusOf(window);
      const WORD key = chord->key;
      if (!action.down() || *action.down()) {
        PostMessageW(window, WM_KEYDOWN, key, KeyParam(key, true));
      }
      if (action.down() && *action.down()) {
        held_keys_.push_back({false, window, {key}});
        return true;
      }
      std::erase_if(held_keys_, [&](const HeldKey& held) {
        return !held.real && held.keys.back() == key;
      });
      PostMessageW(window, WM_KEYUP, key, KeyParam(key, false));
      return true;
    }
    case CephalonActionKind::kText: {
      HWND window = KeyWindow(at ? &*at : nullptr);
      if (!window) return false;
      window = FocusOf(window);
      for (wchar_t unit : Widen(action.text() ? *action.text() : "")) {
        if (unit == L'\n') unit = L'\r';
        PostMessageW(window, WM_CHAR, unit, 1);
      }
      return true;
    }
    default: {
      HWND window = WindowAt(*at);
      if (!window) return false;
      PostPointer(action, window, *at);
      return true;
    }
  }
}

void Input::PostPointer(const CephalonAction& action, HWND window, POINT at) {
  const CephalonButton button =
      action.button() ? *action.button() : CephalonButton::kLeft;
  WPARAM held = 0;
  HWND captured = nullptr;
  for (const auto& [b, h] : held_buttons_) {
    if (h.real) continue;
    held |= ButtonFlag(b);
    captured = h.window;
  }
  // While a button is down, the window it went down in keeps the mouse.
  if (captured && IsWindow(captured)) window = captured;
  const auto post = [&](UINT message, WPARAM flags) {
    PostMessageW(window, message, flags, ClientParam(window, at));
  };
  switch (action.kind()) {
    case CephalonActionKind::kMove:
      post(WM_MOUSEMOVE, held);
      break;
    case CephalonActionKind::kButton:
      post(WM_MOUSEMOVE, held);
      if (!action.down() || *action.down()) {
        post(DownMessage(button), held | ButtonFlag(button));
      }
      if (action.down() && *action.down()) {
        held_buttons_[button] = {false, window, at};
        break;
      }
      held_buttons_.erase(button);
      post(UpMessage(button), held & ~ButtonFlag(button));
      break;
    case CephalonActionKind::kClick: {
      post(WM_MOUSEMOVE, held);
      const int64_t count =
          std::max<int64_t>(1, action.count() ? *action.count() : 1);
      for (int64_t i = 0; i < count; ++i) {
        post(i % 2 ? DoubleMessage(button) : DownMessage(button),
             held | ButtonFlag(button));
        post(UpMessage(button), held);
      }
      break;
    }
    case CephalonActionKind::kScroll: {
      post(WM_MOUSEMOVE, held);
      // Wheel messages carry screen coordinates. Positive dy scrolls down,
      // which Windows counts as negative.
      const LPARAM screen =
          MAKELPARAM(static_cast<short>(at.x), static_cast<short>(at.y));
      if (const int64_t dy = action.dy() ? *action.dy() : 0) {
        const auto delta = static_cast<short>(-WheelDelta(dy));
        PostMessageW(window, WM_MOUSEWHEEL,
                     MAKEWPARAM(static_cast<WORD>(held), delta), screen);
      }
      if (const int64_t dx = action.dx() ? *action.dx() : 0) {
        const auto delta = static_cast<short>(WheelDelta(dx));
        PostMessageW(window, WM_MOUSEHWHEEL,
                     MAKEWPARAM(static_cast<WORD>(held), delta), screen);
      }
      break;
    }
    default:
      break;
  }
}

HWND Input::KeyWindow(const POINT* at) const {
  if (at) {
    if (HWND window = WindowAt(*at)) return GetAncestor(window, GA_ROOT);
  }
  HWND front = GetForegroundWindow();
  if (front && !IsOwnWindow(front)) return front;
  return last_app_ && IsWindow(last_app_) ? last_app_ : nullptr;
}

// Real

std::optional<FlutterError> Input::Real(const CephalonAction& action,
                                        const Chord* chord) {
  const auto at = PointOf(action);
  if (action.kind() == CephalonActionKind::kKey ||
      action.kind() == CephalonActionKind::kText) {
    // The keyboard's focus is the foreground window's: hand it over first,
    // and send nothing where it stayed elsewhere (it may be the bar).
    HWND window = KeyWindow(at ? &*at : nullptr);
    if (!window) return OwnWindow();
    if (GetForegroundWindow() != window &&
        (!SetForegroundWindow(window) || GetForegroundWindow() != window)) {
      return OwnWindow();
    }
    if (action.kind() == CephalonActionKind::kText) {
      std::vector<INPUT> inputs;
      for (wchar_t unit : Widen(action.text() ? *action.text() : "")) {
        if (unit == L'\n') {
          inputs.push_back(KeyInput(VK_RETURN, true));
          inputs.push_back(KeyInput(VK_RETURN, false));
          continue;
        }
        inputs.push_back(CharInput(unit, true));
        inputs.push_back(CharInput(unit, false));
      }
      Send(std::move(inputs));
      return std::nullopt;
    }
    std::vector<WORD> keys = chord->modifiers;
    keys.push_back(chord->key);
    std::vector<INPUT> inputs;
    if (!action.down() || *action.down()) {
      for (WORD key : keys) inputs.push_back(KeyInput(key, true));
    }
    if (action.down() && *action.down()) {
      Send(std::move(inputs));
      held_keys_.push_back({true, window, keys});
      return std::nullopt;
    }
    // `key c up` after `key ctrl+c down` lets go of Ctrl too.
    const auto held = std::find_if(
        held_keys_.rbegin(), held_keys_.rend(), [&](const HeldKey& entry) {
          return entry.real && entry.keys.back() == chord->key;
        });
    if (held != held_keys_.rend()) {
      keys = held->keys;
      held_keys_.erase(std::next(held).base());
    }
    for (auto key = keys.rbegin(); key != keys.rend(); ++key) {
      inputs.push_back(KeyInput(*key, false));
    }
    Send(std::move(inputs));
    return std::nullopt;
  }

  SendPointer(action, *at);
  const bool holding = std::any_of(
      held_buttons_.begin(), held_buttons_.end(),
      [](const auto& entry) { return entry.second.real; });
  if (!holding) ScheduleHome();
  return std::nullopt;
}

void Input::SendPointer(const CephalonAction& action, POINT at) {
  if (!home_) {
    POINT now;
    if (GetCursorPos(&now)) home_ = now;
  }
  timers_->Stop(kHomeTimer);
  const CephalonButton button =
      action.button() ? *action.button() : CephalonButton::kLeft;
  SendMoveTo(at);
  switch (action.kind()) {
    case CephalonActionKind::kButton:
      if (!action.down() || *action.down()) {
        Send({MouseInput(SendFlag(button, true))});
      }
      if (action.down() && *action.down()) {
        held_buttons_[button] = {true, nullptr, at};
        break;
      }
      held_buttons_.erase(button);
      Send({MouseInput(SendFlag(button, false))});
      break;
    case CephalonActionKind::kClick: {
      const int64_t count =
          std::max<int64_t>(1, action.count() ? *action.count() : 1);
      std::vector<INPUT> inputs;
      for (int64_t i = 0; i < count; ++i) {
        inputs.push_back(MouseInput(SendFlag(button, true)));
        inputs.push_back(MouseInput(SendFlag(button, false)));
      }
      Send(std::move(inputs));
      break;
    }
    case CephalonActionKind::kScroll: {
      std::vector<INPUT> inputs;
      // Positive dy scrolls down, which Windows counts as negative.
      if (const int64_t dy = action.dy() ? *action.dy() : 0) {
        inputs.push_back(MouseInput(MOUSEEVENTF_WHEEL, -WheelDelta(dy)));
      }
      if (const int64_t dx = action.dx() ? *action.dx() : 0) {
        inputs.push_back(MouseInput(MOUSEEVENTF_HWHEEL, WheelDelta(dx)));
      }
      Send(std::move(inputs));
      break;
    }
    default:
      break;
  }
}

// A beat for the app to read the pointer where the input put it.
void Input::ScheduleHome() {
  timers_->Start(kHomeTimer, kHomeDelayMs, [this] {
    timers_->Stop(kHomeTimer);
    GoHome();
  });
}

void Input::GoHome() {
  if (!home_) return;
  const POINT home = *home_;
  home_.reset();
  SetCursorPos(home.x, home.y);
}

}  // namespace entoli_cephalon
