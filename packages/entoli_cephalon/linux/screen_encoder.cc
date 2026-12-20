#include "screen_encoder.h"

#include <cmath>
#include <memory>

namespace entoli_cephalon {
namespace {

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

gint fraction_of(double fraction, gint whole, gint low, gint high) {
  return CLAMP(static_cast<gint>(std::lround(fraction * whole)), low, high);
}

bool string_arg(FlValue* args, const char* key, const gchar** out) {
  FlValue* value = arg(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return false;
  }
  *out = fl_value_get_string(value);
  return true;
}

// White with a blue-black border, a little transparent.
void draw_ghost(cairo_t* cr, double x, double y) {
  static const double kArrow[][2] = {{0, 0},    {0, 17},  {4.5, 13},
                                     {7.5, 20}, {10, 19}, {7, 12.5},
                                     {13, 12.5}};
  cairo_save(cr);
  cairo_translate(cr, x, y);
  cairo_scale(cr, 1.3, 1.3);
  cairo_move_to(cr, kArrow[0][0], kArrow[0][1]);
  for (gsize i = 1; i < G_N_ELEMENTS(kArrow); i++) {
    cairo_line_to(cr, kArrow[i][0], kArrow[i][1]);
  }
  cairo_close_path(cr);
  cairo_set_source_rgba(cr, 1, 1, 1, 0.85);
  cairo_fill_preserve(cr);
  cairo_set_source_rgba(cr, 0.05, 0.08, 0.2, 0.9);
  cairo_set_line_width(cr, 1.5);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
  cairo_stroke(cr);
  cairo_restore(cr);
}

struct Job {
  gchar* path;
  ScreenEncoder::Crop crop;
  double max_width;
  ScreenEncoder::Ghost ghost;
};

void free_job(gpointer data) {
  auto* job = static_cast<Job*>(data);
  g_free(job->path);
  delete job;
}

void run_encode(GTask* task, gpointer, gpointer data, GCancellable*) {
  auto* job = static_cast<Job*>(data);
  GError* error = nullptr;
  FlValue* result =
      ScreenEncoder::Encode(job->path, job->crop, job->max_width, job->ghost,
                            &error);
  if (result == nullptr) {
    if (error == nullptr) {
      g_set_error_literal(&error, G_IO_ERROR, G_IO_ERROR_FAILED,
                          "the screenshot could not be encoded");
    }
    g_task_return_error(task, error);
  } else {
    g_task_return_pointer(task, result,
                          reinterpret_cast<GDestroyNotify>(fl_value_unref));
  }
}

void encoded(GObject*, GAsyncResult* result, gpointer user) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlValue) value = static_cast<FlValue*>(
      g_task_propagate_pointer(G_TASK(result), &error));
  g_autoptr(FlMethodResponse) response =
      value != nullptr
          ? FL_METHOD_RESPONSE(fl_method_success_response_new(value))
          : FL_METHOD_RESPONSE(fl_method_error_response_new(
                "encode",
                error != nullptr ? error->message : "the screenshot failed",
                nullptr));
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

FlMethodResponse* Displays::List() {
  g_autoptr(FlValue) list = fl_value_new_list();
  GdkDisplay* display = gdk_display_get_default();
  const gint count =
      display == nullptr ? 0 : gdk_display_get_n_monitors(display);
  // Wayland names no primary monitor.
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
        fl_value_new_bool(primary == nullptr ? i == 0 : monitor == primary));
    fl_value_append_take(list, entry);
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(list));
}

FlValue* ScreenEncoder::Encode(const gchar* path, const Crop& crop,
                               double max_width, const Ghost& ghost,
                               GError** error) {
  g_autoptr(GdkPixbuf) source = gdk_pixbuf_new_from_file(path, error);
  if (source == nullptr) return nullptr;
  const gint width = gdk_pixbuf_get_width(source);
  const gint height = gdk_pixbuf_get_height(source);
  const gint left = fraction_of(crop.left, width, 0, width - 1);
  const gint top = fraction_of(crop.top, height, 0, height - 1);
  const gint crop_width =
      fraction_of(crop.width, width, 1, width - left);
  const gint crop_height =
      fraction_of(crop.height, height, 1, height - top);
  const double scale = max_width > 0 && crop_width > max_width
                           ? max_width / crop_width
                           : 1.0;
  const gint out_width =
      MAX(1, static_cast<gint>(std::lround(crop_width * scale)));
  const gint out_height =
      MAX(1, static_cast<gint>(std::lround(crop_height * scale)));

  // RGB24 drops any alpha, which the JPEG saver refuses.
  cairo_surface_t* surface =
      cairo_image_surface_create(CAIRO_FORMAT_RGB24, out_width, out_height);
  cairo_t* cr = cairo_create(surface);
  cairo_scale(cr, scale, scale);
  gdk_cairo_set_source_pixbuf(cr, source, -left, -top);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
  cairo_paint(cr);
  cairo_identity_matrix(cr);
  if (ghost.visible()) {
    draw_ghost(cr, ghost.x * out_width, ghost.y * out_height);
  }
  cairo_destroy(cr);
  g_autoptr(GdkPixbuf) out =
      gdk_pixbuf_get_from_surface(surface, 0, 0, out_width, out_height);
  cairo_surface_destroy(surface);
  if (out == nullptr) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "the screenshot could not be drawn");
    return nullptr;
  }
  gchar* jpeg = nullptr;
  gsize size = 0;
  if (!gdk_pixbuf_save_to_buffer(out, &jpeg, &size, "jpeg", error, "quality",
                                 "80", nullptr)) {
    return nullptr;
  }
  FlValue* result = fl_value_new_map();
  fl_value_set_string_take(
      result, "jpeg",
      fl_value_new_uint8_list(reinterpret_cast<const uint8_t*>(jpeg), size));
  fl_value_set_string_take(result, "width", fl_value_new_int(out_width));
  fl_value_set_string_take(result, "height", fl_value_new_int(out_height));
  g_free(jpeg);
  return result;
}

void ScreenEncoder::Start(FlMethodCall* call) {
  FlValue* args = fl_method_call_get_args(call);
  const gchar* path = nullptr;
  if (!string_arg(args, "path", &path)) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
        fl_method_error_response_new("bad-args", "path", nullptr));
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  auto* job = new Job{};
  job->path = g_strdup(path);
  job->crop = Crop{number(args, "cropLeft", 0), number(args, "cropTop", 0),
                   number(args, "cropWidth", 1),
                   number(args, "cropHeight", 1)};
  job->max_width = number(args, "maxWidth", 0);
  job->ghost = Ghost{number(args, "ghostX", -1), number(args, "ghostY", -1)};
  GTask* task = g_task_new(nullptr, nullptr, encoded, g_object_ref(call));
  g_task_set_task_data(task, job, free_job);
  g_task_run_in_thread(task, run_encode);
  g_object_unref(task);
}

}  // namespace entoli_cephalon
