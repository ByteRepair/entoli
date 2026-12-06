#include "include/entoli_integrations/entoli_integrations_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include <memory>

#include "music/windows_music.h"
#include "platform_thread.h"

namespace entoli_integrations {
namespace {

class EntoliIntegrationsPlugin : public flutter::Plugin {
 public:
  explicit EntoliIntegrationsPlugin(flutter::PluginRegistrarWindows* registrar)
      : messenger_(registrar->messenger()),
        platform_(registrar),
        music_(&platform_) {
    windows_music::WindowsMusicApi::SetUp(messenger_, &music_);
  }

  ~EntoliIntegrationsPlugin() override {
    windows_music::WindowsMusicApi::SetUp(messenger_, nullptr);
  }

 private:
  flutter::BinaryMessenger* messenger_;
  PlatformThread platform_;
  WindowsMusic music_;
};

}  // namespace
}  // namespace entoli_integrations

void EntoliIntegrationsPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(
      std::make_unique<entoli_integrations::EntoliIntegrationsPlugin>(
          windows_registrar));
}
