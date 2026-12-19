#ifndef ENTOLI_CEPHALON_GHOST_H_
#define ENTOLI_CEPHALON_GHOST_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

#include "displays.h"
#include "timers.h"

namespace entoli_cephalon {

// The ghost's arrow at one scale: premultiplied BGRA, top-down, with the
// tip at (hot_x, hot_y).
struct CursorImage {
  int width = 0;
  int height = 0;
  int hot_x = 0;
  int hot_y = 0;
  std::vector<uint8_t> bgra;
};

CursorImage DrawCursor(double scale);

// Draws [cursor] with its tip at ([x], [y]) over opaque BGRA [pixels].
void BlendCursor(const CursorImage& cursor, int x, int y, uint8_t* pixels,
                 int width, int height, int stride);

// Cephalon's cursor: a click-through, topmost layered window that is left
// out of capture, and drawn into each picture instead.
class Ghost {
 public:
  explicit Ghost(Timers* timers);
  ~Ghost();

  Ghost(const Ghost&) = delete;
  Ghost& operator=(const Ghost&) = delete;

  void Show();
  void MoveTo(double x, double y, int64_t over_ms);
  void Hide();

  // In desktop points; empty while hidden.
  std::optional<std::pair<double, double>> Position() const;

 private:
  void Place(double x, double y);
  void Redraw(double scale);
  void Tick();

  Timers* timers_;
  HWND window_ = nullptr;
  bool visible_ = false;
  bool placed_ = false;
  double x_ = 0;
  double y_ = 0;
  double from_x_ = 0;
  double from_y_ = 0;
  double to_x_ = 0;
  double to_y_ = 0;
  ULONGLONG start_ = 0;
  ULONGLONG duration_ = 0;
  // Read by Show and MoveTo, so an animation's frames need not.
  std::vector<Monitor> monitors_;
  double drawn_scale_ = 0;
  HDC dc_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ original_bitmap_ = nullptr;
  SIZE size_{};
  POINT hot_{};
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_GHOST_H_
