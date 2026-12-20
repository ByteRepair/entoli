#include "include/entoli_cephalon/entoli_cephalon_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>
#include <windows.h>

#include <any>
#include <memory>
#include <vector>

#include "bar.h"
#include "capture.h"
#include "cephalon_api.g.h"
#include "displays.h"
#include "ghost.h"
#include "hotkey.h"
#include "input.h"
#include "timers.h"

namespace entoli_cephalon {
namespace {

using ::flutter::CustomEncodableValue;
using ::flutter::EncodableList;
using ::flutter::EncodableValue;

HWND TopLevelWindow(flutter::PluginRegistrarWindows* registrar) {
  auto* view = registrar->GetView();
  if (!view) return nullptr;
  HWND child = view->GetNativeWindow();
  return child ? GetAncestor(child, GA_ROOT) : nullptr;
}

std::vector<CephalonPath> Paths(const EncodableList& allowed) {
  std::vector<CephalonPath> paths;
  for (const auto& value : allowed) {
    const auto* custom = std::get_if<CustomEncodableValue>(&value);
    if (!custom) continue;
    const std::any& any = *custom;
    if (const auto* path = std::any_cast<CephalonPath>(&any)) {
      paths.push_back(*path);
    }
  }
  return paths;
}

class EntoliCephalonPlugin : public flutter::Plugin, public CephalonHostApi {
 public:
  explicit EntoliCephalonPlugin(flutter::PluginRegistrarWindows* registrar)
      : messenger_(registrar->messenger()),
        flutter_(messenger_),
        ghost_(&timers_),
        capture_(
            &timers_, &ghost_,
            [this](const CephalonPicture& picture) {
              flutter_.Frame(picture, [] {}, [](const FlutterError&) {});
            },
            [this](const FlutterError& error) {
              flutter_.FrameError(error.message(), [] {},
                                  [](const FlutterError&) {});
            }),
        input_(&timers_),
        bar_(TopLevelWindow(registrar)),
        hotkey_([this] { flutter_.Hotkey([] {}, [](const FlutterError&) {}); }) {
    CephalonHostApi::SetUp(messenger_, this);
  }

  ~EntoliCephalonPlugin() override {
    CephalonHostApi::SetUp(messenger_, nullptr);
  }

  void Displays(
      std::function<void(ErrorOr<EncodableList> reply)> result) override {
    const auto monitors = Monitors();
    EncodableList list;
    for (size_t i = 0; i < monitors.size(); ++i) {
      list.push_back(CustomEncodableValue(
          ToDisplay(monitors[i], static_cast<int64_t>(i))));
    }
    result(list);
  }

  void Capture(
      const int64_t* display, const int64_t* max_width,
      std::function<void(ErrorOr<CephalonPicture> reply)> result) override {
    result(capture_.Still(display, max_width));
  }

  std::optional<FlutterError> StartFrames(const int64_t* display,
                                          const int64_t* max_width,
                                          double fps) override {
    return capture_.StartFrames(display, max_width, fps);
  }

  std::optional<FlutterError> StopFrames() override {
    capture_.StopFrames();
    return std::nullopt;
  }

  void Act(const CephalonAction& action, const EncodableList& allowed,
           std::function<void(ErrorOr<CephalonPath> reply)> result) override {
    result(input_.Act(action, Paths(allowed)));
  }

  ErrorOr<std::optional<std::string>> Describe(double x, double y) override {
    return input_.Describe(ToPixel(x, y));
  }

  void ReleaseAll(
      std::function<void(std::optional<FlutterError> reply)> result) override {
    input_.ReleaseAll();
    result(std::nullopt);
  }

  std::optional<FlutterError> ShowGhost() override {
    ghost_.Show();
    return std::nullopt;
  }

  std::optional<FlutterError> MoveGhost(double x, double y,
                                        int64_t over_ms) override {
    ghost_.MoveTo(x, y, over_ms);
    return std::nullopt;
  }

  std::optional<FlutterError> HideGhost() override {
    ghost_.Hide();
    return std::nullopt;
  }

  // Windows gates neither capture nor input behind a permission.
  ErrorOr<CephalonPermissions> Permissions() override {
    return CephalonPermissions(true, true);
  }

  std::optional<FlutterError> Request(const CephalonPermission&) override {
    return std::nullopt;
  }

  std::optional<FlutterError> EnterBar(double height) override {
    return bar_.Enter(height);
  }

  std::optional<FlutterError> LeaveBar() override { return bar_.Leave(); }

  std::optional<FlutterError> FocusBar() override { return bar_.Focus(); }

  std::optional<FlutterError> RegisterHotkey(
      const std::string& shortcut) override {
    return hotkey_.Register(shortcut);
  }

  std::optional<FlutterError> UnregisterHotkey() override {
    return hotkey_.Unregister();
  }

 private:
  flutter::BinaryMessenger* messenger_;
  CephalonFlutterApi flutter_;
  // Declared first among the parts, so it outlives those that use it.
  Timers timers_;
  Ghost ghost_;
  // Qualified: the Capture method hides the class's name here.
  ::entoli_cephalon::Capture capture_;
  Input input_;
  Bar bar_;
  Hotkey hotkey_;
};

}  // namespace
}  // namespace entoli_cephalon

void EntoliCephalonPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(
      std::make_unique<entoli_cephalon::EntoliCephalonPlugin>(
          windows_registrar));
}
