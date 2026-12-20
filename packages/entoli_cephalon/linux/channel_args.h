#ifndef ENTOLI_CEPHALON_LINUX_CHANNEL_ARGS_H_
#define ENTOLI_CEPHALON_LINUX_CHANNEL_ARGS_H_

#include <flutter_linux/flutter_linux.h>

namespace entoli_cephalon::channel_args {

inline FlValue* arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  return value == nullptr || fl_value_get_type(value) == FL_VALUE_TYPE_NULL
             ? nullptr
             : value;
}

inline double number(FlValue* args, const char* key, double fallback) {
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

inline const gchar* string(FlValue* args, const char* key) {
  FlValue* value = arg(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value)
             : nullptr;
}

/// The channel's method and argument names, shared by the plugin and encoder
/// and mirrored by Dart's `LinuxChannel`.
namespace names {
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
constexpr char kPath[] = "path";
constexpr char kCropLeft[] = "cropLeft";
constexpr char kCropTop[] = "cropTop";
constexpr char kCropWidth[] = "cropWidth";
constexpr char kCropHeight[] = "cropHeight";
constexpr char kMaxWidth[] = "maxWidth";
constexpr char kGhostX[] = "ghostX";
constexpr char kGhostY[] = "ghostY";
}  // namespace names

}  // namespace entoli_cephalon::channel_args

#endif  // ENTOLI_CEPHALON_LINUX_CHANNEL_ARGS_H_
