#ifndef ENTOLI_INTEGRATIONS_MUSIC_WINDOWS_MUSIC_H_
#define ENTOLI_INTEGRATIONS_MUSIC_WINDOWS_MUSIC_H_

#include <functional>
#include <optional>

#include "../platform_thread.h"
#include "windows_music_api.g.h"

namespace entoli_integrations {

// The music integration over the Global System Media Transport Controls:
// whichever app has a media session, the one playing first.
class WindowsMusic : public windows_music::WindowsMusicApi {
 public:
  explicit WindowsMusic(PlatformThread* platform) : platform_(platform) {}

  void NowPlaying(
      std::function<void(windows_music::ErrorOr<
                         std::optional<windows_music::WindowsNowPlaying>>
                             reply)> result) override;

  void Command(const windows_music::WindowsMusicCommand& command,
               const int64_t* position_ms, const bool* on,
               std::function<void(std::optional<windows_music::FlutterError>
                                      reply)> result) override;

 private:
  PlatformThread* platform_;
};

}  // namespace entoli_integrations

#endif  // ENTOLI_INTEGRATIONS_MUSIC_WINDOWS_MUSIC_H_
