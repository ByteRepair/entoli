#ifndef ENTOLI_CEPHALON_BAR_H_
#define ENTOLI_CEPHALON_BAR_H_

#include <windows.h>

#include <optional>

#include "cephalon_api.g.h"

namespace entoli_cephalon {

// The app's top-level window as Cephalon's bar: no caption or frame,
// topmost, bottom centre of its monitor's work area (above the taskbar),
// and left out of capture. Leaving puts back all it changed.
class Bar {
 public:
  // [window] is the Flutter top-level window, or null where there is none.
  explicit Bar(HWND window);

  Bar(const Bar&) = delete;
  Bar& operator=(const Bar&) = delete;

  // [height] is in logical points.
  std::optional<FlutterError> Enter(double height);
  std::optional<FlutterError> Leave();
  std::optional<FlutterError> Focus();

 private:
  struct Saved {
    LONG_PTR style;
    LONG_PTR ex_style;
    WINDOWPLACEMENT placement;
    DWORD affinity;
  };

  bool HasWindow() const;

  HWND window_;
  std::optional<Saved> saved_;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_BAR_H_
