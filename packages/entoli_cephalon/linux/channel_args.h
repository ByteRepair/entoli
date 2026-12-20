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

}  // namespace entoli_cephalon::channel_args

#endif  // ENTOLI_CEPHALON_LINUX_CHANNEL_ARGS_H_
