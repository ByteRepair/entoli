#ifndef ENTOLI_CEPHALON_CAPTURE_H_
#define ENTOLI_CEPHALON_CAPTURE_H_

#include <windows.h>

#include <cstdint>
#include <functional>

#include "cephalon_api.g.h"
#include "ghost.h"
#include "timers.h"

namespace entoli_cephalon {

// Pictures of one display as JPEG, scaled to fit a width, with the ghost
// drawn in. Entoli's windows are kept out by their display affinity, which
// GDI capture honours as Desktop Duplication does.
class Capture {
 public:
  using FrameSink = std::function<void(const CephalonPicture&)>;

  Capture(Timers* timers, const Ghost* ghost, FrameSink frames);
  ~Capture();

  Capture(const Capture&) = delete;
  Capture& operator=(const Capture&) = delete;

  ErrorOr<CephalonPicture> Still(const int64_t* display,
                                 const int64_t* max_width);

  // Repeats at [fps] even when nothing changed, so the ghost's moves over a
  // still screen are seen.
  std::optional<FlutterError> StartFrames(const int64_t* display,
                                          const int64_t* max_width,
                                          double fps);
  void StopFrames();

 private:
  Timers* timers_;
  const Ghost* ghost_;
  FrameSink frames_;
  bool has_display_ = false;
  int64_t display_ = 0;
  bool has_max_width_ = false;
  int64_t max_width_ = 0;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_CAPTURE_H_
