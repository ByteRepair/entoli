#include "bar.h"

#include <algorithm>
#include <cmath>

#include "displays.h"
#include "win_util.h"

namespace entoli_cephalon {
namespace {

constexpr double kMargin = 12;
constexpr double kMinHeight = 32;
constexpr double kMaxWidth = 760;
constexpr double kWidthShare = 0.6;

constexpr LONG_PTR kFrameStyles =
    WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
constexpr LONG_PTR kFrameExStyles = WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                                    WS_EX_CLIENTEDGE | WS_EX_STATICEDGE;
// Set by ShowWindow and SetWindowPlacement, never written directly.
constexpr LONG_PTR kShowStyles = WS_MAXIMIZE | WS_MINIMIZE | WS_VISIBLE;

FlutterError NoWindow() {
  return FlutterError("noWindow", "Entoli's window is not open");
}

double ScaleOf(HMONITOR handle) {
  for (const auto& monitor : Monitors()) {
    if (monitor.handle == handle) return monitor.scale;
  }
  return 1.0;
}

int Pixels(double points, double scale) {
  return static_cast<int>(std::lround(points * scale));
}

}  // namespace

Bar::Bar(HWND window) : window_(window) {}

bool Bar::HasWindow() const { return window_ && IsWindow(window_); }

std::optional<FlutterError> Bar::Enter(double height) {
  if (!HasWindow()) return NoWindow();
  if (!saved_) {
    Saved saved{};
    saved.style = GetWindowLongPtrW(window_, GWL_STYLE);
    saved.ex_style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    saved.placement.length = sizeof(saved.placement);
    GetWindowPlacement(window_, &saved.placement);
    GetWindowDisplayAffinity(window_, &saved.affinity);
    saved_ = saved;
  }
  if (IsZoomed(window_) || IsIconic(window_)) ShowWindow(window_, SW_RESTORE);

  const LONG_PTR style = GetWindowLongPtrW(window_, GWL_STYLE);
  SetWindowLongPtrW(window_, GWL_STYLE, style & ~kFrameStyles);
  const LONG_PTR ex_style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
  SetWindowLongPtrW(window_, GWL_EXSTYLE, ex_style & ~kFrameExStyles);
  // Windows before 10 2004 lack the exclusion; there the bar shows black
  // in a capture rather than not at all.
  if (!SetWindowDisplayAffinity(window_, WDA_EXCLUDEFROMCAPTURE)) {
    SetWindowDisplayAffinity(window_, WDA_MONITOR);
  }

  HMONITOR monitor = MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfoW(monitor, &info);
  const RECT& work = info.rcWork;
  const double scale = ScaleOf(monitor);
  const int work_width = work.right - work.left;
  const int width = std::min(Pixels(kMaxWidth, scale),
                             static_cast<int>(work_width * kWidthShare));
  const int bar_height = Pixels(std::max(height, kMinHeight), scale);
  const int x = work.left + (work_width - width) / 2;
  const int y = work.bottom - Pixels(kMargin, scale) - bar_height;
  SetWindowPos(window_, HWND_TOPMOST, x, y, width, bar_height,
               SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  return std::nullopt;
}

std::optional<FlutterError> Bar::Leave() {
  if (!saved_) return std::nullopt;
  const Saved saved = *saved_;
  saved_.reset();
  if (!HasWindow()) return NoWindow();

  SetWindowDisplayAffinity(window_, saved.affinity);
  const LONG_PTR style = GetWindowLongPtrW(window_, GWL_STYLE);
  SetWindowLongPtrW(window_, GWL_STYLE,
                    (saved.style & ~kShowStyles) | (style & kShowStyles));
  // Topmost only changes through SetWindowPos.
  const LONG_PTR ex_style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
  SetWindowLongPtrW(window_, GWL_EXSTYLE,
                    (saved.ex_style & ~WS_EX_TOPMOST) |
                        (ex_style & WS_EX_TOPMOST));
  const bool topmost = (saved.ex_style & WS_EX_TOPMOST) != 0;
  SetWindowPos(window_, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  SetWindowPlacement(window_, &saved.placement);
  return std::nullopt;
}

std::optional<FlutterError> Bar::Focus() {
  if (!HasWindow()) return NoWindow();
  if (IsIconic(window_)) ShowWindow(window_, SW_RESTORE);
  // Allowed while this process received the last input, which a hotkey
  // press counts as; otherwise borrow the foreground thread's input state.
  if (!SetForegroundWindow(window_)) {
    const DWORD self = GetCurrentThreadId();
    const DWORD foreground =
        GetWindowThreadProcessId(GetForegroundWindow(), nullptr);
    const bool attach = foreground != 0 && foreground != self;
    if (attach) AttachThreadInput(self, foreground, TRUE);
    BringWindowToTop(window_);
    SetForegroundWindow(window_);
    if (attach) AttachThreadInput(self, foreground, FALSE);
  }
  SetFocus(window_);
  return std::nullopt;
}

}  // namespace entoli_cephalon
