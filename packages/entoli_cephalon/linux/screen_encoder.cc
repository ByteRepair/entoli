#include "screen_encoder.h"

#include <algorithm>
#include <cmath>

#include "channel_args.h"

namespace entoli_cephalon {
namespace {

using channel_args::number;

namespace channel = entoli_cephalon::channel_args::names;

gint fraction_of(double fraction, gint whole, gint low, gint high) {
  if (!std::isfinite(fraction)) return low;
  const double value = std::clamp(fraction * whole, static_cast<double>(low),
                                  static_cast<double>(high));
  return static_cast<gint>(std::lround(value));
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

// Runs off the main thread: nothing here touches the display.
FlValue* encode(const Job& job, GError** error) {
  g_autoptr(GdkPixbuf) source = gdk_pixbuf_new_from_file(job.path, error);
  if (source == nullptr) return nullptr;
  const gint width = gdk_pixbuf_get_width(source);
  const gint height = gdk_pixbuf_get_height(source);
  if (width <= 0 || height <= 0) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "the screenshot is empty");
    return nullptr;
  }
  const gint left = fraction_of(job.crop.left, width, 0, width - 1);
  const gint top = fraction_of(job.crop.top, height, 0, height - 1);
  const gint crop_width =
      fraction_of(job.crop.width, width, 1, width - left);
  const gint crop_height =
      fraction_of(job.crop.height, height, 1, height - top);
  const double scale = job.max_width > 0 && crop_width > job.max_width
                           ? job.max_width / crop_width
                           : 1.0;
  const gint out_width =
      MAX(1, static_cast<gint>(std::lround(crop_width * scale)));
  const gint out_height =
      MAX(1, static_cast<gint>(std::lround(crop_height * scale)));

  // RGB24 drops any alpha, which the JPEG saver refuses.
  cairo_surface_t* surface =
      cairo_image_surface_create(CAIRO_FORMAT_RGB24, out_width, out_height);
  if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(surface);
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "the screenshot could not be drawn");
    return nullptr;
  }
  cairo_t* cr = cairo_create(surface);
  if (cairo_status(cr) != CAIRO_STATUS_SUCCESS) {
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "the screenshot could not be drawn");
    return nullptr;
  }
  cairo_scale(cr, scale, scale);
  gdk_cairo_set_source_pixbuf(cr, source, -left, -top);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
  cairo_paint(cr);
  cairo_identity_matrix(cr);
  if (job.ghost.visible()) {
    const double x = std::clamp(job.ghost.x, 0.0, 1.0) * (out_width - 1);
    const double y = std::clamp(job.ghost.y, 0.0, 1.0) * (out_height - 1);
    draw_ghost(cr, x, y);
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

void free_job(gpointer data) {
  auto* job = static_cast<Job*>(data);
  g_free(job->path);
  delete job;
}

void run_encode(GTask* task, gpointer, gpointer data, GCancellable*) {
  auto* job = static_cast<Job*>(data);
  GError* error = nullptr;
  FlValue* result = encode(*job, &error);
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
                "capture",
                error != nullptr ? error->message : "the screenshot failed",
                nullptr));
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

void ScreenEncoder::Start(FlMethodCall* call) {
  FlValue* args = fl_method_call_get_args(call);
  const gchar* path = channel_args::string(args, channel::kPath);
  if (path == nullptr) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
        fl_method_error_response_new("invalid", channel::kPath, nullptr));
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  auto* job = new Job{};
  job->path = g_strdup(path);
  job->crop = Crop{number(args, channel::kCropLeft, 0),
                   number(args, channel::kCropTop, 0),
                   number(args, channel::kCropWidth, 1),
                   number(args, channel::kCropHeight, 1)};
  job->max_width = number(args, channel::kMaxWidth, 0);
  job->ghost = Ghost{number(args, channel::kGhostX, -1),
                     number(args, channel::kGhostY, -1)};
  GTask* task = g_task_new(nullptr, nullptr, encoded, g_object_ref(call));
  g_task_set_task_data(task, job, free_job);
  g_task_run_in_thread(task, run_encode);
  g_object_unref(task);
}

}  // namespace entoli_cephalon
