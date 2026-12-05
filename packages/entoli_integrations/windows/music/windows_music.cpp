#include "windows_music.h"

#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Control.h>

#include <algorithm>
#include <chrono>
#include <exception>
#include <string>

namespace entoli_integrations {
namespace {

using windows_music::ErrorOr;
using windows_music::FlutterError;
using windows_music::WindowsMusicCommand;
using windows_music::WindowsMusicState;
using windows_music::WindowsNowPlaying;
using winrt::Windows::ApplicationModel::AppInfo;
using winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSession;
using winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSessionManager;
using Status = winrt::Windows::Media::Control::
    GlobalSystemMediaTransportControlsSessionPlaybackStatus;

// A session playing, else the one the system calls current; null where no
// app has one.
GlobalSystemMediaTransportControlsSession Session() {
  static const auto manager =
      GlobalSystemMediaTransportControlsSessionManager::RequestAsync().get();
  for (const auto& session : manager.GetSessions()) {
    try {
      if (session.GetPlaybackInfo().PlaybackStatus() == Status::Playing) {
        return session;
      }
    } catch (const winrt::hresult_error&) {
      // A session closing as it is asked.
    }
  }
  return manager.GetCurrentSession();
}

// The app's display name, where Windows knows one for its AUMID.
std::string Player(const winrt::hstring& aumid) {
  try {
    auto name =
        AppInfo::GetFromAppUserModelId(aumid).DisplayInfo().DisplayName();
    if (!name.empty()) return winrt::to_string(name);
  } catch (const winrt::hresult_error&) {
  }
  return winrt::to_string(aumid);
}

int64_t Milliseconds(winrt::Windows::Foundation::TimeSpan span) {
  return std::chrono::duration_cast<std::chrono::milliseconds>(span).count();
}

std::optional<WindowsNowPlaying> Read() {
  auto session = Session();
  if (!session) return std::nullopt;
  auto info = session.GetPlaybackInfo();
  auto status = info.PlaybackStatus();
  // Null from a session caught mid-change, and a call on null crashes.
  auto properties = session.TryGetMediaPropertiesAsync().get();
  WindowsNowPlaying now(status == Status::Playing  ? WindowsMusicState::kPlaying
                        : status == Status::Paused ? WindowsMusicState::kPaused
                                                   : WindowsMusicState::kStopped);
  if (now.state() == WindowsMusicState::kStopped &&
      (!properties || properties.Title().empty())) {
    return std::nullopt;
  }
  now.set_player(Player(session.SourceAppUserModelId()));
  if (properties) {
    if (auto v = properties.Title(); !v.empty()) {
      now.set_title(winrt::to_string(v));
    }
    if (auto v = properties.Artist(); !v.empty()) {
      now.set_artist(winrt::to_string(v));
    }
    if (auto v = properties.AlbumTitle(); !v.empty()) {
      now.set_album(winrt::to_string(v));
    }
  }

  // An app that reports no timeline leaves it all zero.
  auto timeline = session.GetTimelineProperties();
  auto duration = timeline.EndTime() - timeline.StartTime();
  if (duration.count() > 0) {
    // Position is as of LastUpdatedTime, which a playing app need not
    // refresh while it plays.
    auto position = timeline.Position() - timeline.StartTime();
    auto updated = timeline.LastUpdatedTime();
    if (status == Status::Playing &&
        updated.time_since_epoch().count() > 0) {
      position += winrt::clock::now() - updated;
    }
    position = std::clamp(position, decltype(position)::zero(), duration);
    now.set_position_ms(Milliseconds(position));
    now.set_duration_ms(Milliseconds(duration));
  }
  if (auto shuffle = info.IsShuffleActive()) now.set_shuffle(shuffle.Value());
  return now;
}

std::optional<FlutterError> Send(WindowsMusicCommand command,
                                 std::optional<int64_t> position_ms,
                                 std::optional<bool> on) {
  auto session = Session();
  if (!session) {
    return FlutterError("no-session", "No app is playing anything.");
  }
  bool taken = false;
  switch (command) {
    case WindowsMusicCommand::kPlay:
      taken = session.TryPlayAsync().get();
      break;
    case WindowsMusicCommand::kPause:
      taken = session.TryPauseAsync().get();
      break;
    case WindowsMusicCommand::kNext:
      taken = session.TrySkipNextAsync().get();
      break;
    case WindowsMusicCommand::kPrevious:
      taken = session.TrySkipPreviousAsync().get();
      break;
    case WindowsMusicCommand::kSeek: {
      if (!position_ms) return FlutterError("argument", "No position.");
      // In the timeline's own frame, which need not start at zero.
      auto target = session.GetTimelineProperties().StartTime() +
                    std::chrono::milliseconds(*position_ms);
      taken = session.TryChangePlaybackPositionAsync(target.count()).get();
      break;
    }
    case WindowsMusicCommand::kShuffle:
      if (!on) return FlutterError("argument", "No shuffle state.");
      taken = session.TryChangeShuffleActiveAsync(*on).get();
      break;
  }
  if (!taken) {
    return FlutterError("refused", Player(session.SourceAppUserModelId()) +
                                       " did not take it.");
  }
  return std::nullopt;
}

// Called in a catch: anything escaping the worker thread would terminate the
// app.
FlutterError Failure() {
  try {
    throw;
  } catch (const winrt::hresult_error& error) {
    return FlutterError("winrt", winrt::to_string(error.message()));
  } catch (const std::exception& error) {
    return FlutterError("failed", error.what());
  } catch (...) {
    return FlutterError("failed", "Unknown error.");
  }
}

// Runs [work] off the platform thread and answers [result] with what it
// returns, or with what it threw.
template <typename Reply, typename Work>
void Answer(PlatformThread* platform, std::function<void(Reply)> result,
            Work work) {
  platform->Run([result = std::move(result),
                 work = std::move(work)]() -> PlatformThread::Reply {
    auto reply = [&]() -> Reply {
      try {
        return work();
      } catch (...) {
        return Reply(Failure());
      }
    }();
    return [result, reply]() { result(reply); };
  });
}

}  // namespace

void WindowsMusic::NowPlaying(
    std::function<void(ErrorOr<std::optional<WindowsNowPlaying>> reply)>
        result) {
  Answer(platform_, std::move(result), Read);
}

void WindowsMusic::Command(
    const WindowsMusicCommand& command, const int64_t* position_ms,
    const bool* on,
    std::function<void(std::optional<FlutterError> reply)> result) {
  std::optional<int64_t> position =
      position_ms ? std::optional<int64_t>(*position_ms) : std::nullopt;
  std::optional<bool> shuffle = on ? std::optional<bool>(*on) : std::nullopt;
  Answer(platform_, std::move(result), [command, position, shuffle] {
    return Send(command, position, shuffle);
  });
}

}  // namespace entoli_integrations
