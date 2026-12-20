#include "include/entoli_cephalon/entoli_cephalon_plugin.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include "bar_window.h"
#include "screen_encoder.h"

// Linux answers this channel rather than the Pigeon contract: the portals and
// AT-SPI are Dart over D-Bus, and this is only what needs GTK.

namespace {

using entoli_cephalon::BarWindow;
using entoli_cephalon::Displays;
using entoli_cephalon::ScreenEncoder;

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

FlValue* arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  return value == nullptr || fl_value_get_type(value) == FL_VALUE_TYPE_NULL
             ? nullptr
             : value;
}

double number(FlValue* args, const char* key, double fallback) {
  FlValue* value = arg(args, key);
  if (value == nullptr) return fallback;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_FLOAT:
      return fl_value_get_float(value);
    case FL_VALUE_TYPE_INT:
      return static_cast<double>(fl_value_get_int(value));
    default:
      return fallback;
  }
}

const gchar* string(FlValue* args, const char* key) {
  FlValue* value = arg(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value)
             : nullptr;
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
    if (method == Method::kDisplays) {
      response = Displays::List();
    } else if (bar_.window() == nullptr) {
      response = FL_METHOD_RESPONSE(
          fl_method_error_response_new("no-window", "no window yet", nullptr));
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
          response =
              FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
          break;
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
