#include "timers.h"

#include "win_util.h"

namespace entoli_cephalon {
namespace {

constexpr wchar_t kClass[] = L"EntoliCephalonTimers";

}  // namespace

Timers::Timers() {
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = WndProc;
  window_class.hInstance = ModuleInstance();
  window_class.lpszClassName = kClass;
  RegisterClassExW(&window_class);
  window_ = CreateWindowExW(0, kClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                            nullptr, ModuleInstance(), this);
}

Timers::~Timers() {
  if (window_) DestroyWindow(window_);
}

void Timers::Start(UINT_PTR id, UINT interval_ms, std::function<void()> tick) {
  ticks_[id] = std::move(tick);
  SetTimer(window_, id, interval_ms, nullptr);
}

void Timers::Stop(UINT_PTR id) {
  KillTimer(window_, id);
  ticks_.erase(id);
}

LRESULT CALLBACK Timers::WndProc(HWND window, UINT message, WPARAM wparam,
                                 LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  } else if (message == WM_TIMER) {
    auto* self =
        reinterpret_cast<Timers*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (!self) return 0;
    auto found = self->ticks_.find(wparam);
    if (found == self->ticks_.end()) return 0;
    // A copy: the tick may stop its own timer.
    auto tick = found->second;
    tick();
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace entoli_cephalon
