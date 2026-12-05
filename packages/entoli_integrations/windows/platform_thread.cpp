#include "platform_thread.h"

#include <winrt/base.h>

#include <memory>
#include <optional>
#include <thread>

namespace entoli_integrations {

PlatformThread::PlatformThread(flutter::PluginRegistrarWindows* registrar)
    : registrar_(registrar),
      message_(RegisterWindowMessageW(L"io.byterepair.entoli.integrations")) {
  delegate_ = registrar_->RegisterTopLevelWindowProcDelegate(
      [message = message_](HWND, UINT msg, WPARAM,
                           LPARAM lparam) -> std::optional<LRESULT> {
        if (msg != message) return std::nullopt;
        std::unique_ptr<Reply> reply(reinterpret_cast<Reply*>(lparam));
        (*reply)();
        return 0;
      });
}

PlatformThread::~PlatformThread() {
  registrar_->UnregisterTopLevelWindowProcDelegate(delegate_);
}

void PlatformThread::Run(std::function<Reply()> work) {
  // Found per call: plugins register before the runner parents the view.
  HWND window = GetAncestor(registrar_->GetView()->GetNativeWindow(), GA_ROOT);
  UINT message = message_;
  std::thread([window, message, work = std::move(work)]() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    auto reply = std::make_unique<Reply>(work());
    if (PostMessageW(window, message, 0,
                     reinterpret_cast<LPARAM>(reply.get()))) {
      reply.release();
    }
    winrt::uninit_apartment();
  }).detach();
}

}  // namespace entoli_integrations
