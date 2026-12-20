#include "include/entoli_cephalon/entoli_cephalon_plugin.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include "bar_window.h"
#include "channel_args.h"
#include "screen_encoder.h"

// Linux answers this channel rather than the Pigeon contract: the portals and
// AT-SPI are Dart over D-Bus, and this is only what needs GTK.

namespace {

using entoli_cephalon::BarWindow;
using entoli_cephalon::ScreenEncoder;
using namespace entoli_cephalon::channel_args;

namespace channel {
constexpr char kName[] = "agent_chat/cephalon_linux";
constexpr char kEncode[] = "encode";
constexpr char kDisplays[] = "displays";
constexpr char kEnterBar[] = "enterBar";
constexpr char kLeaveBar[] = "leaveBar";
constexpr char kFocusBar[] = "focusBar";
constexpr char kHideForCapture[] = "hideForCapture";
constexpr char kShowAfterCapture[] = "showAfterCapture";
constexpr char kHeight[] = "height";
constexpr char kToken[] = "token";
}  // namespace channel

enum class Method {
  kEncode,
  kDisplays,
  kEnterBar,
  kLeaveBar,
  kFocusBar,
  kHideForCapture,
  kShowAfterCapture,
  kUnknown,
};

Method MethodOf(const gchar* name) {
  if (g_strcmp0(name, channel::kEncode) == 0) return Method::kEncode;
  if (g_strcmp0(name, channel::kDisplays) == 0) return Method::kDisplays;
  if (g_strcmp0(name, channel::kEnterBar) == 0) return Method::kEnterBar;
  if (g_strcmp0(name, channel::kLeaveBar) == 0) return Method::kLeaveBar;
  if (g_strcmp0(name, channel::kFocusBar) == 0) return Method::kFocusBar;
  if (g_strcmp0(name, channel::kHideForCapture) == 0) {
    return Method::kHideForCapture;
  }
  if (g_strcmp0(name, channel::kShowAfterCapture) == 0) {
    return Method::kShowAfterCapture;
  }
  return Method::kUnknown;
}

// The monitors, in GDK's logical pixels. Wayland names no primary monitor.
FlMethodResponse* ListDisplays() {
  g_autoptr(FlValue) list = fl_value_new_list();
  GdkDisplay* display = gdk_display_get_default();
  const gint count =
      display == nullptr ? 0 : gdk_display_get_n_monitors(display);
  GdkMonitor* primary =
      display == nullptr ? nullptr : gdk_display_get_primary_monitor(display);
  for (gint i = 0; i < count; i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    FlValue* entry = fl_value_new_map();
    fl_value_set_string_take(entry, "id", fl_value_new_int(i));
    fl_value_set_string_take(entry, "left", fl_value_new_float(geometry.x));
    fl_value_set_string_take(entry, "top", fl_value_new_float(geometry.y));
    fl_value_set_string_take(entry, "width", fl_value_new_float(geometry.width));
    fl_value_set_string_take(entry, "height",
                             fl_value_new_float(geometry.height));
    fl_value_set_string_take(
        entry, "scale",
        fl_value_new_float(gdk_monitor_get_scale_factor(monitor)));
    fl_value_set_string_take(
        entry, "primary",
        fl_value_new_bool(primary != nullptr && monitor == primary));
    fl_value_append_take(list, entry);
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(list));
}

// The channel's one handler: dispatches a typed method to the bar or the
// encoder.
class CephalonPlugin {
 public:
  explicit CephalonPlugin(FlPluginRegistrar* registrar) : bar_(registrar) {}

  void Handle(FlMethodCall* call) {
    const Method method = MethodOf(fl_method_call_get_name(call));
    if (method == Method::kEncode) {
      ScreenEncoder::Start(call);
      return;
    }
    FlValue* args = fl_method_call_get_args(call);
    g_autoptr(FlMethodResponse) response = nullptr;
    if (method == Method::kUnknown) {
      response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    } else if (method == Method::kDisplays) {
      response = ListDisplays();
    } else if (bar_.window() == nullptr) {
      response = FL_METHOD_RESPONSE(
          fl_method_error_response_new("noWindow", "no window yet", nullptr));
    } else {
      switch (method) {
        case Method::kEnterBar:
          bar_.Enter(number(args, channel::kHeight, 72));
          break;
        case Method::kLeaveBar:
          bar_.Leave();
          break;
        case Method::kFocusBar:
          bar_.Focus(string(args, channel::kToken));
          break;
        case Method::kHideForCapture:
          bar_.HideForCapture();
          break;
        case Method::kShowAfterCapture:
          bar_.ShowAfterCapture();
          break;
        case Method::kUnknown:
        case Method::kEncode:
        case Method::kDisplays:
          break;
      }
      if (response == nullptr) {
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
      }
    }
    fl_method_call_respond(call, response, nullptr);
  }

 private:
  BarWindow bar_;
};

void handle(FlMethodChannel*, FlMethodCall* call, gpointer user) {
  static_cast<CephalonPlugin*>(user)->Handle(call);
}

void free_plugin(gpointer data) { delete static_cast<CephalonPlugin*>(data); }

}  // namespace

void entoli_cephalon_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  auto* plugin = new CephalonPlugin(registrar);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), channel::kName,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle, plugin,
                                            free_plugin);
}
