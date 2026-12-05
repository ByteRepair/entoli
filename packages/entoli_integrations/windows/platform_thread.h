#ifndef ENTOLI_INTEGRATIONS_PLATFORM_THREAD_H_
#define ENTOLI_INTEGRATIONS_PLATFORM_THREAD_H_

#include <flutter/plugin_registrar_windows.h>
#include <windows.h>

#include <functional>

namespace entoli_integrations {

// Runs blocking WinRT work off the platform thread and hands its reply back
// to it: a WinRT `.get()` may not block the UI's single-threaded apartment,
// and a channel is answered on the platform thread.
class PlatformThread {
 public:
  // What runs on the platform thread once the work is done.
  using Reply = std::function<void()>;

  explicit PlatformThread(flutter::PluginRegistrarWindows* registrar);
  ~PlatformThread();

  PlatformThread(const PlatformThread&) = delete;
  PlatformThread& operator=(const PlatformThread&) = delete;

  // Called on the platform thread. [work] runs on a thread of its own in the
  // multithreaded apartment; the reply it returns runs on this one.
  void Run(std::function<Reply()> work);

 private:
  flutter::PluginRegistrarWindows* registrar_;
  UINT message_;
  int delegate_;
};

}  // namespace entoli_integrations

#endif  // ENTOLI_INTEGRATIONS_PLATFORM_THREAD_H_
