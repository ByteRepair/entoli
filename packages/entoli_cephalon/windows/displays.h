#ifndef ENTOLI_CEPHALON_DISPLAYS_H_
#define ENTOLI_CEPHALON_DISPLAYS_H_

#include <windows.h>

#include <vector>

#include "cephalon_api.g.h"

namespace entoli_cephalon {

// One monitor, in the physical pixels of the virtual screen (the runner is
// per-monitor DPI aware). Its desktop points are its pixels over [scale], so
// a point maps back to pixels by the scale of the monitor it falls on.
struct Monitor {
  HMONITOR handle;
  RECT bounds;
  RECT work;
  double scale;
  bool primary;
};

// In the system's enumeration order, which is what a display id indexes.
std::vector<Monitor> Monitors();

// The monitor [id] names, or the primary one where it is null; [found_id]
// is set to its id.
const Monitor* MonitorById(const std::vector<Monitor>& monitors,
                           const int64_t* id, int64_t* found_id);

// The monitor holding the desktop point, or the nearest one.
const Monitor* MonitorAt(const std::vector<Monitor>& monitors, double x,
                         double y);

POINT ToPixels(double x, double y);

CephalonDisplay ToDisplay(const Monitor& monitor, int64_t id);

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_DISPLAYS_H_
