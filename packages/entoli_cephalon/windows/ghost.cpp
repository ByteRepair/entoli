#include "ghost.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "displays.h"
#include "win_util.h"

namespace entoli_cephalon {
namespace {

constexpr wchar_t kClass[] = L"EntoliCephalonGhost";
constexpr UINT_PTR kMoveTimer = 1;
constexpr UINT kFrameMs = 16;

// The arrow in desktop points, tip at the origin.
constexpr double kArrow[][2] = {{0, 0},      {0, 17},     {4.2, 13.2},
                                {7, 19.5},   {9.6, 18.4}, {6.9, 12.3},
                                {12.3, 12.3}};
constexpr int kCorners = static_cast<int>(sizeof(kArrow) / sizeof(kArrow[0]));
constexpr double kArrowWidth = 12.3;
constexpr double kArrowHeight = 19.5;
constexpr double kBorder = 1.4;
constexpr double kMargin = 2.0;
constexpr double kOpacity = 0.92;
// #0B1B3A, as blue, green, red.
constexpr double kBorderColor[3] = {0x3A / 255.0, 0x1B / 255.0, 0x0B / 255.0};

bool Inside(double x, double y) {
  bool inside = false;
  for (int i = 0, j = kCorners - 1; i < kCorners; j = i++) {
    const double xi = kArrow[i][0], yi = kArrow[i][1];
    const double xj = kArrow[j][0], yj = kArrow[j][1];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
      inside = !inside;
    }
  }
  return inside;
}

double EdgeDistance(double x, double y) {
  double nearest = 1e9;
  for (int i = 0, j = kCorners - 1; i < kCorners; j = i++) {
    const double ax = kArrow[j][0], ay = kArrow[j][1];
    const double ex = kArrow[i][0] - ax, ey = kArrow[i][1] - ay;
    const double t = std::clamp(
        ((x - ax) * ex + (y - ay) * ey) / (ex * ex + ey * ey), 0.0, 1.0);
    nearest = std::min(nearest, std::hypot(x - (ax + t * ex), y - (ay + t * ey)));
  }
  return nearest;
}

}  // namespace

CursorImage DrawCursor(double scale) {
  constexpr int kSamples = 4;
  CursorImage image;
  image.hot_x = image.hot_y = static_cast<int>(std::ceil(kMargin * scale));
  image.width =
      static_cast<int>(std::ceil((kArrowWidth + 2 * kMargin) * scale));
  image.height =
      static_cast<int>(std::ceil((kArrowHeight + 2 * kMargin) * scale));
  image.bgra.assign(static_cast<size_t>(image.width) * image.height * 4, 0);
  for (int py = 0; py < image.height; ++py) {
    for (int px = 0; px < image.width; ++px) {
      double color[3] = {0, 0, 0};
      double alpha = 0;
      for (int sy = 0; sy < kSamples; ++sy) {
        for (int sx = 0; sx < kSamples; ++sx) {
          const double x = (px - image.hot_x + (sx + 0.5) / kSamples) / scale;
          const double y = (py - image.hot_y + (sy + 0.5) / kSamples) / scale;
          if (Inside(x, y)) {
            for (double& c : color) c += 1;
            alpha += 1;
          } else if (EdgeDistance(x, y) < kBorder) {
            for (int c = 0; c < 3; ++c) color[c] += kBorderColor[c];
            alpha += 1;
          }
        }
      }
      const double weight = kOpacity / (kSamples * kSamples);
      uint8_t* out =
          &image.bgra[(static_cast<size_t>(py) * image.width + px) * 4];
      for (int c = 0; c < 3; ++c) {
        out[c] = static_cast<uint8_t>(color[c] * weight * 255 + 0.5);
      }
      out[3] = static_cast<uint8_t>(alpha * weight * 255 + 0.5);
    }
  }
  return image;
}

void BlendCursor(const CursorImage& cursor, int x, int y, uint8_t* pixels,
                 int width, int height, int stride) {
  for (int cy = 0; cy < cursor.height; ++cy) {
    const int dy = y - cursor.hot_y + cy;
    if (dy < 0 || dy >= height) continue;
    for (int cx = 0; cx < cursor.width; ++cx) {
      const int dx = x - cursor.hot_x + cx;
      if (dx < 0 || dx >= width) continue;
      const uint8_t* source =
          &cursor.bgra[(static_cast<size_t>(cy) * cursor.width + cx) * 4];
      uint8_t* target = pixels + static_cast<size_t>(dy) * stride + dx * 4;
      const int rest = 255 - source[3];
      for (int c = 0; c < 3; ++c) {
        target[c] = static_cast<uint8_t>(source[c] + (target[c] * rest + 127) / 255);
      }
    }
  }
}

Ghost::Ghost(Timers* timers) : timers_(timers) {}

Ghost::~Ghost() {
  timers_->Stop(kMoveTimer);
  if (window_) DestroyWindow(window_);
  if (dc_) {
    SelectObject(dc_, original_bitmap_);
    DeleteDC(dc_);
  }
  if (bitmap_) DeleteObject(bitmap_);
}

void Ghost::Show() {
  if (!window_) {
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.lpfnWndProc = DefWindowProcW;
    window_class.hInstance = ModuleInstance();
    window_class.lpszClassName = kClass;
    RegisterClassExW(&window_class);
    window_ = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT |
                                  WS_EX_TOPMOST | WS_EX_NOACTIVATE |
                                  WS_EX_TOOLWINDOW,
                              kClass, L"", WS_POPUP, 0, 0, 1, 1, nullptr,
                              nullptr, ModuleInstance(), nullptr);
    if (!window_) return;
    // Needs Windows 10 2004 or later; before it this acts as WDA_MONITOR,
    // and the ghost shows black in other apps' captures.
    SetWindowDisplayAffinity(window_, WDA_EXCLUDEFROMCAPTURE);
  }
  if (!placed_) {
    const auto monitors = Monitors();
    int64_t id = 0;
    if (const Monitor* primary = MonitorById(monitors, nullptr, &id)) {
      const RECT& bounds = primary->bounds;
      x_ = (bounds.left + bounds.right) / 2.0 / primary->scale;
      y_ = (bounds.top + bounds.bottom) / 2.0 / primary->scale;
    }
    placed_ = true;
  }
  visible_ = true;
  Place(x_, y_);
  SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

void Ghost::MoveTo(double x, double y, int64_t over_ms) {
  placed_ = true;
  timers_->Stop(kMoveTimer);
  if (!visible_ || over_ms <= 0) {
    x_ = x;
    y_ = y;
    if (visible_) Place(x_, y_);
    return;
  }
  from_x_ = x_;
  from_y_ = y_;
  to_x_ = x;
  to_y_ = y;
  start_ = GetTickCount64();
  duration_ = static_cast<ULONGLONG>(over_ms);
  timers_->Start(kMoveTimer, kFrameMs, [this] { Tick(); });
}

void Ghost::Hide() {
  timers_->Stop(kMoveTimer);
  visible_ = false;
  if (window_) ShowWindow(window_, SW_HIDE);
}

std::optional<std::pair<double, double>> Ghost::Position() const {
  if (!visible_) return std::nullopt;
  return std::make_pair(x_, y_);
}

void Ghost::Tick() {
  const double t = std::min(
      1.0, static_cast<double>(GetTickCount64() - start_) /
               static_cast<double>(duration_));
  const double eased = 1 - (1 - t) * (1 - t) * (1 - t);
  x_ = from_x_ + (to_x_ - from_x_) * eased;
  y_ = from_y_ + (to_y_ - from_y_) * eased;
  Place(x_, y_);
  if (t >= 1) timers_->Stop(kMoveTimer);
}

void Ghost::Place(double x, double y) {
  if (!window_) return;
  const auto monitors = Monitors();
  const Monitor* monitor = MonitorAt(monitors, x, y);
  const double scale = monitor ? monitor->scale : 1.0;
  if (scale != drawn_scale_) Redraw(scale);
  if (!bitmap_) return;
  POINT at{static_cast<LONG>(std::lround(x * scale)) - hot_.x,
           static_cast<LONG>(std::lround(y * scale)) - hot_.y};
  POINT origin{0, 0};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  UpdateLayeredWindow(window_, nullptr, &at, &size_, dc_, &origin, 0, &blend,
                      ULW_ALPHA);
}

void Ghost::Redraw(double scale) {
  const CursorImage image = DrawCursor(scale);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = image.width;
  info.bmiHeader.biHeight = -image.height;  // Top-down.
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP bitmap =
      CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!bitmap) return;
  std::memcpy(bits, image.bgra.data(), image.bgra.size());
  if (!dc_) {
    dc_ = CreateCompatibleDC(nullptr);
    original_bitmap_ = SelectObject(dc_, bitmap);
  } else {
    SelectObject(dc_, bitmap);
  }
  if (bitmap_) DeleteObject(bitmap_);
  bitmap_ = bitmap;
  size_ = {image.width, image.height};
  hot_ = {image.hot_x, image.hot_y};
  drawn_scale_ = scale;
}

}  // namespace entoli_cephalon
