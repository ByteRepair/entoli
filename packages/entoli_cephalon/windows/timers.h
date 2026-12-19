#ifndef ENTOLI_CEPHALON_TIMERS_H_
#define ENTOLI_CEPHALON_TIMERS_H_

#include <windows.h>

#include <functional>
#include <map>

namespace entoli_cephalon {

// Repeating timers on the platform thread, by a message-only window of the
// plugin's own rather than the app's, whose timer ids are not ours.
class Timers {
 public:
  Timers();
  ~Timers();

  Timers(const Timers&) = delete;
  Timers& operator=(const Timers&) = delete;

  // Replaces any timer already under [id].
  void Start(UINT_PTR id, UINT interval_ms, std::function<void()> tick);
  void Stop(UINT_PTR id);

 private:
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam);

  HWND window_ = nullptr;
  std::map<UINT_PTR, std::function<void()>> ticks_;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_TIMERS_H_
