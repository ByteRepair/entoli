#include "displays.h"

#include <shellscalingapi.h>

#include <cmath>

namespace entoli_cephalon {
namespace {

BOOL CALLBACK Collect(HMONITOR handle, HDC, LPRECT, LPARAM data) {
  auto* monitors = reinterpret_cast<std::vector<Monitor>*>(data);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(handle, &info)) return TRUE;
  UINT dpi_x = 96;
  UINT dpi_y = 96;
  if (FAILED(GetDpiForMonitor(handle, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y))) {
    dpi_x = 96;
  }
  monitors->push_back({handle, info.rcMonitor, info.rcWork, dpi_x / 96.0,
                       (info.dwFlags & MONITORINFOF_PRIMARY) != 0});
  return TRUE;
}

}  // namespace

std::vector<Monitor> Monitors() {
  std::vector<Monitor> monitors;
  EnumDisplayMonitors(nullptr, nullptr, Collect,
                      reinterpret_cast<LPARAM>(&monitors));
  return monitors;
}

const Monitor* MonitorById(const std::vector<Monitor>& monitors,
                           const int64_t* id, int64_t* found_id) {
  for (size_t i = 0; i < monitors.size(); ++i) {
    const auto index = static_cast<int64_t>(i);
    if (id ? *id == index : monitors[i].primary) {
      *found_id = index;
      return &monitors[i];
    }
  }
  return nullptr;
}

const Monitor* MonitorAt(const std::vector<Monitor>& monitors, double x,
                         double y) {
  const Monitor* nearest = nullptr;
  double nearest_distance = 0;
  for (const auto& monitor : monitors) {
    const double left = monitor.bounds.left / monitor.scale;
    const double top = monitor.bounds.top / monitor.scale;
    const double right = monitor.bounds.right / monitor.scale;
    const double bottom = monitor.bounds.bottom / monitor.scale;
    const double dx = x < left ? left - x : (x >= right ? x - right : 0);
    const double dy = y < top ? top - y : (y >= bottom ? y - bottom : 0);
    const double distance = dx * dx + dy * dy;
    if (!nearest || distance < nearest_distance) {
      nearest = &monitor;
      nearest_distance = distance;
    }
  }
  return nearest;
}

POINT ToPixels(double x, double y) {
  const auto monitors = Monitors();
  const Monitor* monitor = MonitorAt(monitors, x, y);
  const double scale = monitor ? monitor->scale : 1.0;
  return {static_cast<LONG>(std::lround(x * scale)),
          static_cast<LONG>(std::lround(y * scale))};
}

CephalonDisplay ToDisplay(const Monitor& monitor, int64_t id) {
  const RECT& bounds = monitor.bounds;
  return CephalonDisplay(id, bounds.left / monitor.scale,
                         bounds.top / monitor.scale,
                         (bounds.right - bounds.left) / monitor.scale,
                         (bounds.bottom - bounds.top) / monitor.scale,
                         monitor.scale, monitor.primary);
}

}  // namespace entoli_cephalon
