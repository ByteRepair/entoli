#include "input.h"

#include <dwmapi.h>
#include <oleauto.h>

#include <algorithm>
#include <climits>
#include <iterator>
#include <string>
#include <utility>

#include "displays.h"
#include "keys.h"
#include "win_util.h"

namespace entoli_cephalon {
namespace {

using Microsoft::WRL::ComPtr;

constexpr UINT_PTR kHomeTimer = 3;
constexpr UINT kHomeDelayMs = 50;
constexpr DWORD kAutomationTimeoutMs = 2000;
constexpr ULONGLONG kSettleMs = 500;
constexpr DWORD kSettleStepMs = 20;
// Set on every event sent, so Cephalon's can be told from the user's.
constexpr ULONG_PTR kMarker = static_cast<ULONG_PTR>(0x4365706861);

FlutterError Invalid(const std::string& what) {
  return FlutterError("invalid", what);
}

// An optional field of an action, or [otherwise] where it was left out.
template <typename T>
T ValueOr(const T* value, T otherwise) {
  return value ? *value : otherwise;
}

// Whether an app got what it was asked to do. One that did not answer in
// time has it all the same: a button that opens a dialog may answer only once
// that closes, and another path would press it twice.
bool Reached(HRESULT result) {
  return SUCCEEDED(result) || result == static_cast<HRESULT>(UIA_E_TIMEOUT);
}

FlutterError OwnWindow() {
  return FlutterError("ownWindow", "Only Entoli's own window is there");
}

std::wstring Property(IUIAutomationElement* element, PROPERTYID id) {
  VARIANT value;
  VariantInit(&value);
  std::wstring text;
  if (SUCCEEDED(element->GetCurrentPropertyValue(id, &value)) &&
      value.vt == VT_BSTR && value.bstrVal) {
    text.assign(value.bstrVal, SysStringLen(value.bstrVal));
  }
  VariantClear(&value);
  return text;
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

UINT InsertInput(std::vector<INPUT> inputs) {
  const UINT wanted = static_cast<UINT>(inputs.size());
  if (wanted == 0) return 0;
  return SendInput(wanted, inputs.data(), sizeof(INPUT));
}

bool Send(std::vector<INPUT> inputs) {
  const UINT wanted = static_cast<UINT>(inputs.size());
  return InsertInput(std::move(inputs)) == wanted;
}

bool SendMoveTo(POINT at) {
  const int left = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const int top = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int width = std::max(2, GetSystemMetrics(SM_CXVIRTUALSCREEN));
  const int height = std::max(2, GetSystemMetrics(SM_CYVIRTUALSCREEN));
  INPUT input = MouseInput(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE |
                           MOUSEEVENTF_VIRTUALDESK);
  input.mi.dx = MulDiv(at.x - left, 65535, width - 1);
  input.mi.dy = MulDiv(at.y - top, 65535, height - 1);
  return Send({input});
}

}  // namespace

ErrorOr<InputOperation> InputOperation::Parse(const CephalonAction& action) {
  InputOperation op;
  op.kind = action.kind();
  if (action.x() && action.y()) op.at = ToPixel(*action.x(), *action.y());
  if (op.pointer() && !op.at) return Invalid("The action needs a point");
  op.button = ValueOr(action.button(), CephalonButton::kLeft);
  op.hold = ValueOr(action.hold(), false);
  op.count = std::clamp<int64_t>(ValueOr<int64_t>(action.count(), 1), 1, 3);
  op.dy = ValueOr<int64_t>(action.dy(), 0);
  op.dx = ValueOr<int64_t>(action.dx(), 0);
  op.text = Widen(ValueOr<std::string>(action.text(), ""));
  switch (op.kind) {
    case CephalonActionKind::kKey: {
      const std::string key = ValueOr<std::string>(action.key(), "");
      if (key.empty()) return Invalid("Unknown key ");
      op.chord = ParseChord(key);
      if (!op.chord) return Invalid("Unknown key " + key);
      break;
    }
    case CephalonActionKind::kButton:
      if (!action.down()) return Invalid("The button action needs down");
      op.down = *action.down();
      break;
    default:
      break;
  }
  return op;
}

bool HeldInput::ContinuesRealPress(const InputOperation& op) const {
  switch (op.kind) {
    case CephalonActionKind::kMove:
      return HoldsRealButton();
    case CephalonActionKind::kButton: {
      const auto it = buttons_.find(op.button);
      return !op.down && it != buttons_.end() && it->second.real;
    }
    default:
      return false;
  }
}

bool HeldInput::HoldsRealButton() const {
  return std::any_of(buttons_.begin(), buttons_.end(),
                     [](const auto& entry) { return entry.second.real; });
}

std::optional<HeldInput::Button> HeldInput::TakeButton(CephalonButton button) {
  const auto it = buttons_.find(button);
  if (it == buttons_.end()) return std::nullopt;
  const Button held = it->second;
  buttons_.erase(it);
  return held;
}

void HeldInput::MoveButtons(bool real, POINT at) {
  for (auto& [button, held] : buttons_) {
    if (held.real == real) held.at = at;
  }
}

WPARAM HeldInput::ModifierFlags() const {
  WPARAM flags = 0;
  for (const Key& held : keys_) {
    for (WORD key : held.keys) {
      if (key == VK_CONTROL) flags |= MK_CONTROL;
      if (key == VK_SHIFT) flags |= MK_SHIFT;
    }
  }
  return flags;
}

void HeldInput::RememberHome() {
  if (home_) return;
  POINT now;
  if (GetCursorPos(&now)) home_ = now;
}

std::optional<POINT> HeldInput::TakeHome() {
  const auto home = home_;
  home_.reset();
  return home;
}

Input* Input::active_ = nullptr;

Input::Input(Timers* timers) : timers_(timers) {
  active_ = this;
  HWND front = GetForegroundWindow();
  if (front && !IsOwnWindow(front)) last_app_ = front;
  hook_ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                          nullptr, OnForeground, 0, 0, WINEVENT_OUTOFCONTEXT);
}

Input::~Input() {
  ReleaseAll();
  timers_->Stop(kHomeTimer);
  if (hook_) UnhookWinEvent(hook_);
  if (active_ == this) active_ = nullptr;
}

void CALLBACK Input::OnForeground(HWINEVENTHOOK, DWORD, HWND window, LONG,
                                  LONG, DWORD, DWORD) {
  if (active_ && window && !IsOwnWindow(window)) {
    active_->last_app_ = window;
  }
}

ErrorOr<CephalonPath> Input::Act(const CephalonAction& action,
                                 const std::vector<CephalonPath>& allowed) {
  const auto parsed = InputOperation::Parse(action);
  if (parsed.has_error()) return parsed.error();
  const InputOperation& op = parsed.value();
  const auto allows = [&](CephalonPath path) {
    return std::find(allowed.begin(), allowed.end(), path) != allowed.end();
  };

  // A press made the real way is moved and let go of the real way too.
  const bool real_press = held_.ContinuesRealPress(op);
  if (real_press) {
    if (op.pointer() && OverOwnWindow(*op.at)) {
      // Never send to Entoli's own window, but let a held button go at its
      // last point outside it rather than leaving it stuck.
      if (op.kind == CephalonActionKind::kButton && !op.down) {
        ReleaseHeldButton(op.button);
      }
      return OwnWindow();
    }
  } else {
    if (allows(CephalonPath::kAccessibility) && ViaAccessibility(op)) {
      return CephalonPath::kAccessibility;
    }
    if (allows(CephalonPath::kTargeted) && Targeted(op)) {
      return CephalonPath::kTargeted;
    }
    // Only Entoli is there: nothing else to reach, by any path.
    if (op.pointer() && OverOwnWindow(*op.at) && !WindowAt(*op.at)) {
      return OwnWindow();
    }
  }
  if (!allows(CephalonPath::kRealPointer)) {
    return FlutterError("needsRealPointer",
                        "Only the real pointer would do this");
  }
  // The real pointer clicks whatever is on top, which may be the bar.
  if (!real_press && op.pointer() && OverOwnWindow(*op.at)) return OwnWindow();
  if (auto error = Real(op)) return *error;
  return CephalonPath::kRealPointer;
}

void Input::ReleaseAll() {
  const auto& keys = held_.keys();
  for (auto key = keys.rbegin(); key != keys.rend(); ++key) {
    for (auto code = key->keys.rbegin(); code != key->keys.rend(); ++code) {
      if (key->real) {
        Send({KeyInput(*code, false)});
      } else if (IsWindow(key->window)) {
        PostMessageW(key->window, WM_KEYUP, *code, KeyParam(*code, false));
      }
    }
  }
  held_.ClearKeys();
  for (const auto& [button, held] : held_.buttons()) {
    if (held.real) {
      Send({MouseInput(SendFlag(button, false))});
    } else if (IsWindow(held.window)) {
      PostMessageW(held.window, UpMessage(button), 0,
                   ClientParam(held.window, held.at));
    }
  }
  held_.ClearButtons();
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

std::optional<std::string> Input::Describe(POINT at) {
  if (OverOwnWindow(at)) return std::nullopt;
  IUIAutomation* automation = Automation();
  ComPtr<IUIAutomationElement> element;
  if (!automation || FAILED(automation->ElementFromPoint(at, &element)) ||
      !element) {
    return std::nullopt;
  }
  ComPtr<IUIAutomationTreeWalker> walker;
  automation->get_ControlViewWalker(&walker);
  std::wstring name = Property(element.Get(), UIA_NamePropertyId);
  for (int depth = 0; name.empty() && walker && depth < 3; ++depth) {
    ComPtr<IUIAutomationElement> parent;
    if (FAILED(walker->GetParentElement(element.Get(), &parent)) || !parent) {
      break;
    }
    element = parent;
    name = Property(element.Get(), UIA_NamePropertyId);
  }
  wchar_t window[256] = L"";
  GetWindowTextW(GetAncestor(WindowAt(at), GA_ROOT), window, 256);
  return Narrow(Property(element.Get(), UIA_LocalizedControlTypePropertyId) +
                L" \"" + name + L"\" in window \"" + window + L"\"");
}

bool Input::ViaAccessibility(const InputOperation& op) {
  switch (op.kind) {
    case CephalonActionKind::kClick:
      if (op.button != CephalonButton::kLeft || op.count != 1) return false;
      return Press(*op.at);
    case CephalonActionKind::kText: {
      const auto& at = op.at;
      return Insert(op.text, at ? &*at : nullptr);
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
          invoke && Reached(invoke->Invoke())) {
        return true;
      }
      ComPtr<IUIAutomationTogglePattern> toggle;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_TogglePatternId,
                                                 IID_PPV_ARGS(&toggle))) &&
          toggle && Reached(toggle->Toggle())) {
        return true;
      }
      ComPtr<IUIAutomationSelectionItemPattern> select;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_SelectionItemPatternId,
                                                 IID_PPV_ARGS(&select))) &&
          select && Reached(select->Select())) {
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
  const HRESULT set = value->SetValue(wanted);
  SysFreeString(wanted);
  if (FAILED(set)) return Reached(set);
  // Some controls report success and change nothing. Others, Chromium's among
  // them, change a moment later: typed again meanwhile, the text would be
  // there twice.
  const ULONGLONG deadline = GetTickCount64() + kSettleMs;
  do {
    BSTR after = nullptr;
    value->get_CurrentValue(&after);
    const bool landed = after && SysStringLen(after) > 0;
    SysFreeString(after);
    if (landed) return true;
    Sleep(kSettleStepMs);
  } while (GetTickCount64() < deadline);
  return false;
}

// Targeted

bool Input::Targeted(const InputOperation& op) {
  switch (op.kind) {
    case CephalonActionKind::kKey: {
      const Chord& chord = *op.chord;
      // A posted message cannot hold a modifier down for the app to read.
      if (!chord.modifiers.empty() || IsModifier(chord.key)) return false;
      HWND window = KeyWindow(op.at ? &*op.at : nullptr);
      if (!window) return false;
      window = FocusOf(window);
      const WORD key = chord.key;
      if (!PostMessageW(window, WM_KEYDOWN, key, KeyParam(key, true))) {
        return false;
      }
      if (op.hold) {
        held_.AddKey({false, window, {key}});
        return true;
      }
      if (!PostMessageW(window, WM_KEYUP, key, KeyParam(key, false))) {
        // The key is down in the target; keep it so ReleaseAll lifts it.
        held_.AddKey({false, window, {key}});
      }
      // The key-down was delivered: do not fall back and send it twice.
      return true;
    }
    case CephalonActionKind::kText: {
      HWND window = KeyWindow(op.at ? &*op.at : nullptr);
      if (!window) return false;
      window = FocusOf(window);
      bool sent = false;
      for (wchar_t unit : op.text) {
        if (unit == L'\n') unit = L'\r';
        if (PostMessageW(window, WM_CHAR, unit, 1)) sent = true;
      }
      // Any character posted is delivered; falling back would duplicate the
      // prefix.
      return sent;
    }
    default: {
      HWND window = WindowAt(*op.at);
      if (!window) return false;
      return PostPointer(op, window, *op.at);
    }
  }
}

bool Input::PostPointer(const InputOperation& op, HWND window, POINT at) {
  const CephalonButton button = op.button;
  WPARAM held = held_.ModifierFlags();
  HWND captured = nullptr;
  for (const auto& [b, h] : held_.buttons()) {
    if (h.real) continue;
    held |= ButtonFlag(b);
    captured = h.window;
  }
  // While a button is down, the window it went down in keeps the mouse.
  if (captured && IsWindow(captured)) window = captured;
  bool any = false;
  const auto post_at = [&](UINT message, WPARAM flags, LPARAM lparam) {
    const bool ok = PostMessageW(window, message, flags, lparam) != 0;
    any = any || ok;
    return ok;
  };
  const auto post = [&](UINT message, WPARAM flags) {
    return post_at(message, flags, ClientParam(window, at));
  };
  switch (op.kind) {
    case CephalonActionKind::kMove:
      post(WM_MOUSEMOVE, held);
      held_.MoveButtons(false, at);
      break;
    case CephalonActionKind::kButton:
      post(WM_MOUSEMOVE, held);
      if (op.down) {
        if (post(DownMessage(button), held | ButtonFlag(button))) {
          held_.SetButton(button, {false, window, at});
        }
        break;
      }
      held_.RemoveButton(button);
      post(UpMessage(button), held & ~ButtonFlag(button));
      break;
    case CephalonActionKind::kClick: {
      post(WM_MOUSEMOVE, held);
      for (int64_t i = 0; i < op.count; ++i) {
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
      if (op.dy != 0) {
        const auto delta = static_cast<short>(-WheelDelta(op.dy));
        post_at(WM_MOUSEWHEEL, MAKEWPARAM(static_cast<WORD>(held), delta),
                screen);
      }
      if (op.dx != 0) {
        const auto delta = static_cast<short>(WheelDelta(op.dx));
        post_at(WM_MOUSEHWHEEL, MAKEWPARAM(static_cast<WORD>(held), delta),
                screen);
      }
      break;
    }
    default:
      break;
  }
  // Any posted event means the path delivered something: do not fall back and
  // duplicate it.
  return any;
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

std::optional<FlutterError> Input::Real(const InputOperation& op) {
  if (op.keyboard()) {
    // The keyboard's focus is the foreground window's: hand it over first,
    // and send nothing where it stayed elsewhere (it may be the bar).
    HWND window = KeyWindow(op.at ? &*op.at : nullptr);
    if (!window) return OwnWindow();
    if (GetForegroundWindow() != window &&
        (!SetForegroundWindow(window) || GetForegroundWindow() != window)) {
      return OwnWindow();
    }
    if (op.kind == CephalonActionKind::kText) {
      std::vector<INPUT> inputs;
      for (wchar_t unit : op.text) {
        if (unit == L'\n') {
          inputs.push_back(KeyInput(VK_RETURN, true));
          inputs.push_back(KeyInput(VK_RETURN, false));
          continue;
        }
        inputs.push_back(CharInput(unit, true));
        inputs.push_back(CharInput(unit, false));
      }
      if (!Send(std::move(inputs))) return Invalid("The input could not be sent");
      return std::nullopt;
    }
    std::vector<WORD> keys = op.chord->modifiers;
    keys.push_back(op.chord->key);
    std::vector<INPUT> inputs;
    for (WORD key : keys) inputs.push_back(KeyInput(key, true));
    if (!op.hold) {
      for (auto key = keys.rbegin(); key != keys.rend(); ++key) {
        inputs.push_back(KeyInput(*key, false));
      }
    }
    const UINT wanted = static_cast<UINT>(inputs.size());
    const UINT inserted = InsertInput(std::move(inputs));
    if (inserted == 0) return Invalid("The input could not be sent");
    if (op.hold || inserted != wanted) {
      // A held or partial chord can leave keys down; keep them so ReleaseAll
      // lifts them.
      held_.AddKey({true, window, keys});
    }
    if (inserted != wanted) return Invalid("The input could not be sent");
    return std::nullopt;
  }

  const bool sent = SendPointer(op, *op.at);
  if (!held_.HoldsRealButton()) ScheduleHome();
  if (!sent) return Invalid("The input could not be sent");
  return std::nullopt;
}

bool Input::SendPointer(const InputOperation& op, POINT at) {
  held_.RememberHome();
  timers_->Stop(kHomeTimer);
  if (!SendMoveTo(at)) return false;
  switch (op.kind) {
    case CephalonActionKind::kMove:
      held_.MoveButtons(true, at);
      return true;
    case CephalonActionKind::kButton:
      if (op.down) {
        if (!Send({MouseInput(SendFlag(op.button, true))})) return false;
        held_.SetButton(op.button, {true, nullptr, at});
        return true;
      }
      held_.RemoveButton(op.button);
      return Send({MouseInput(SendFlag(op.button, false))});
    case CephalonActionKind::kClick: {
      std::vector<INPUT> inputs;
      for (int64_t i = 0; i < op.count; ++i) {
        inputs.push_back(MouseInput(SendFlag(op.button, true)));
        inputs.push_back(MouseInput(SendFlag(op.button, false)));
      }
      const UINT wanted = static_cast<UINT>(inputs.size());
      const UINT inserted = InsertInput(std::move(inputs));
      if (inserted < wanted) {
        // A partial click batch that ends on a down leaves the button held.
        if (inserted % 2 == 1) held_.SetButton(op.button, {true, nullptr, at});
        return false;
      }
      return true;
    }
    case CephalonActionKind::kScroll: {
      std::vector<INPUT> inputs;
      // Positive dy scrolls down, which Windows counts as negative.
      if (op.dy != 0) {
        inputs.push_back(MouseInput(MOUSEEVENTF_WHEEL, -WheelDelta(op.dy)));
      }
      if (op.dx != 0) {
        inputs.push_back(MouseInput(MOUSEEVENTF_HWHEEL, WheelDelta(op.dx)));
      }
      return Send(std::move(inputs));
    }
    default:
      return true;
  }
}

void Input::ReleaseHeldButton(CephalonButton button) {
  const auto state = held_.TakeButton(button);
  if (!state) return;
  if (state->real) {
    if (SendMoveTo(state->at)) Send({MouseInput(SendFlag(button, false))});
    if (!held_.HoldsRealButton()) ScheduleHome();
  } else if (IsWindow(state->window)) {
    PostMessageW(state->window, UpMessage(button), 0,
                 ClientParam(state->window, state->at));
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
  if (const auto home = held_.TakeHome()) {
    SetCursorPos(home->x, home->y);
  }
}

}  // namespace entoli_cephalon
