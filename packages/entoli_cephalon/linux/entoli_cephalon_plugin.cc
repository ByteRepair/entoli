#include "include/entoli_cephalon/entoli_cephalon_plugin.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cmath>

// Linux answers this channel rather than the Pigeon contract: the portals and
// AT-SPI are Dart over D-Bus, and this is only what needs GTK.

namespace {

constexpr gint kBarWidth = 720;
constexpr gint kMargin = 12;

struct Plugin {
  FlPluginRegistrar* registrar;
  gboolean in_bar;
  gboolean hidden;
  gboolean was_active;  // had focus before hide_for_capture
  // The window as it was before the bar.
  gint x, y, width, height;
  gboolean decorated, maximized;
};

struct Job {
  gchar* path;
  double crop[4];  // left, top, width, height, in fractions of the image
  double max_width;
  double ghost[2];  // in fractions of the crop, negative for none
};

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

GtkWindow* window_of(Plugin* self) {
  FlView* view = fl_plugin_registrar_get_view(self->registrar);
  if (view == nullptr) return nullptr;
  GtkWidget* top = gtk_widget_get_toplevel(GTK_WIDGET(view));
  return GTK_IS_WINDOW(top) ? GTK_WINDOW(top) : nullptr;
}

GdkMonitor* monitor_of(GtkWindow* window) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(window));
  GdkMonitor* monitor =
      surface == nullptr ? nullptr
                         : gdk_display_get_monitor_at_window(display, surface);
  if (monitor == nullptr) monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  return monitor;
}

FlMethodResponse* displays() {
  g_autoptr(FlValue) list = fl_value_new_list();
  GdkDisplay* display = gdk_display_get_default();
  const gint count = display == nullptr ? 0 : gdk_display_get_n_monitors(display);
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

// On Wayland the compositor places windows and keeps none above the rest, so
// there the bar is an undecorated window of the bar's size wherever it lands.
void enter_bar(Plugin* self, GtkWindow* window, double height) {
  if (!self->in_bar) {
    self->maximized = gtk_window_is_maximized(window);
    self->decorated = gtk_window_get_decorated(window);
    gtk_window_get_size(window, &self->width, &self->height);
    gtk_window_get_position(window, &self->x, &self->y);
    self->in_bar = TRUE;
  }
  if (self->maximized) gtk_window_unmaximize(window);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  GdkMonitor* monitor = monitor_of(window);
  GdkRectangle area = {0, 0, kBarWidth + 2 * kMargin, 0};
  if (monitor != nullptr) gdk_monitor_get_workarea(monitor, &area);
  const gint width = MAX(1, MIN(kBarWidth, area.width - 2 * kMargin));
  const gint bar_height = MAX(1, static_cast<gint>(std::lround(height)));
  gtk_window_resize(window, width, bar_height);
  if (monitor != nullptr) {
    gtk_window_move(window, area.x + (area.width - width) / 2,
                    area.y + area.height - bar_height - kMargin);
  }
}

void leave_bar(Plugin* self, GtkWindow* window) {
  if (!self->in_bar) return;
  self->in_bar = FALSE;
  gtk_window_set_keep_above(window, FALSE);
  gtk_window_set_decorated(window, self->decorated);
  gtk_window_resize(window, self->width, self->height);
  gtk_window_move(window, self->x, self->y);
  if (self->maximized) gtk_window_maximize(window);
}

void focus_bar(GtkWindow* window, FlValue* args) {
  // A shortcut's activation token is what lets the compositor hand over
  // focus; without one GNOME may only mark the window as wanting attention.
  FlValue* token = arg(args, "token");
  if (token != nullptr && fl_value_get_type(token) == FL_VALUE_TYPE_STRING) {
    gtk_window_set_startup_id(window, fl_value_get_string(token));
  }
  gtk_window_present(window);
}

void hide_for_capture(Plugin* self, GtkWindow* window) {
  if (!gtk_widget_get_visible(GTK_WIDGET(window))) return;
  self->hidden = TRUE;
  self->was_active = gtk_window_is_active(window);
  gtk_widget_hide(GTK_WIDGET(window));
  gdk_display_flush(gtk_widget_get_display(GTK_WIDGET(window)));
}

void show_after_capture(Plugin* self, GtkWindow* window) {
  if (!self->hidden) return;
  self->hidden = FALSE;
  // Mapped again, the window takes focus back only if it had it, so neither
  // the user typing in the bar nor the app in front loses it.
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_widget_show(GTK_WIDGET(window));
  gtk_window_set_focus_on_map(window, TRUE);
  if (self->was_active) gtk_window_present(window);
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

gint fraction_of(double fraction, gint whole, gint low, gint high) {
  return CLAMP(static_cast<gint>(std::lround(fraction * whole)), low, high);
}

// Runs off the main thread: nothing here touches the display.
FlValue* encode(const Job* job, GError** error) {
  g_autoptr(GdkPixbuf) source = gdk_pixbuf_new_from_file(job->path, error);
  if (source == nullptr) return nullptr;
  const gint width = gdk_pixbuf_get_width(source);
  const gint height = gdk_pixbuf_get_height(source);
  const gint left = fraction_of(job->crop[0], width, 0, width - 1);
  const gint top = fraction_of(job->crop[1], height, 0, height - 1);
  const gint crop_width = fraction_of(job->crop[2], width, 1, width - left);
  const gint crop_height = fraction_of(job->crop[3], height, 1, height - top);
  const double scale = job->max_width > 0 && crop_width > job->max_width
                           ? job->max_width / crop_width
                           : 1.0;
  const gint out_width = MAX(1, static_cast<gint>(std::lround(crop_width * scale)));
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
  if (job->ghost[0] >= 0 && job->ghost[1] >= 0) {
    draw_ghost(cr, job->ghost[0] * out_width, job->ghost[1] * out_height);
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
  g_free(job);
}

void run_encode(GTask* task, gpointer, gpointer data, GCancellable*) {
  GError* error = nullptr;
  FlValue* result = encode(static_cast<Job*>(data), &error);
  if (result == nullptr) {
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
          : FL_METHOD_RESPONSE(
                fl_method_error_response_new("encode", error->message, nullptr));
  fl_method_call_respond(call, response, nullptr);
}

// Decoding and encoding a whole screen takes long enough to stall the UI, so
// it runs on a worker thread and answers from the main loop.
void start_encode(FlMethodCall* call) {
  FlValue* args = fl_method_call_get_args(call);
  FlValue* path = arg(args, "path");
  if (path == nullptr || fl_value_get_type(path) != FL_VALUE_TYPE_STRING) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
        fl_method_error_response_new("bad-args", "path", nullptr));
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  auto* job = g_new0(Job, 1);
  job->path = g_strdup(fl_value_get_string(path));
  job->crop[0] = number(args, "cropLeft", 0);
  job->crop[1] = number(args, "cropTop", 0);
  job->crop[2] = number(args, "cropWidth", 1);
  job->crop[3] = number(args, "cropHeight", 1);
  job->max_width = number(args, "maxWidth", 0);
  job->ghost[0] = number(args, "ghostX", -1);
  job->ghost[1] = number(args, "ghostY", -1);
  GTask* task = g_task_new(nullptr, nullptr, encoded, g_object_ref(call));
  g_task_set_task_data(task, job, free_job);
  g_task_run_in_thread(task, run_encode);
  g_object_unref(task);
}

void handle(FlMethodChannel*, FlMethodCall* call, gpointer user) {
  auto* self = static_cast<Plugin*>(user);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "encode") == 0) {
    start_encode(call);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  GtkWindow* window = window_of(self);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "displays") == 0) {
    response = displays();
  } else if (window == nullptr) {
    response = FL_METHOD_RESPONSE(
        fl_method_error_response_new("no-window", "no window yet", nullptr));
  } else {
    if (g_strcmp0(method, "enterBar") == 0) {
      enter_bar(self, window, number(args, "height", 72));
    } else if (g_strcmp0(method, "leaveBar") == 0) {
      leave_bar(self, window);
    } else if (g_strcmp0(method, "focusBar") == 0) {
      focus_bar(window, args);
    } else if (g_strcmp0(method, "hideForCapture") == 0) {
      hide_for_capture(self, window);
    } else if (g_strcmp0(method, "showAfterCapture") == 0) {
      show_after_capture(self, window);
    } else {
      response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    }
    if (response == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  }
  fl_method_call_respond(call, response, nullptr);
}

void free_plugin(gpointer data) {
  auto* self = static_cast<Plugin*>(data);
  g_clear_object(&self->registrar);
  g_free(self);
}

}  // namespace

void entoli_cephalon_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  auto* self = g_new0(Plugin, 1);
  self->registrar = FL_PLUGIN_REGISTRAR(g_object_ref(registrar));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "agent_chat/cephalon_linux",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle, self, free_plugin);
}
