#include "bar_window.h"

#include <cmath>

namespace entoli_cephalon {
namespace {

constexpr gint kBarWidth = 720;
constexpr gint kMargin = 12;

}  // namespace

BarWindow::BarWindow(FlPluginRegistrar* registrar)
    : registrar_(FL_PLUGIN_REGISTRAR(g_object_ref(registrar))) {}

BarWindow::~BarWindow() { g_clear_object(&registrar_); }

GtkWindow* BarWindow::window() const {
  FlView* view = fl_plugin_registrar_get_view(registrar_);
  if (view == nullptr) return nullptr;
  GtkWidget* top = gtk_widget_get_toplevel(GTK_WIDGET(view));
  return GTK_IS_WINDOW(top) ? GTK_WINDOW(top) : nullptr;
}

GdkMonitor* BarWindow::MonitorOf(GtkWindow* window) const {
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

// On Wayland the compositor places windows and keeps none above the rest, so
// there the bar is an undecorated window of the bar's size wherever it lands.
void BarWindow::Enter(double height) {
  GtkWindow* window = this->window();
  if (window == nullptr) return;
  if (!in_bar_) {
    maximized_ = gtk_window_is_maximized(window);
    decorated_ = gtk_window_get_decorated(window);
    GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(window));
    const int state = surface == nullptr ? 0 : gdk_window_get_state(surface);
    fullscreen_ = (state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
    keep_above_ = (state & GDK_WINDOW_STATE_ABOVE) != 0;
    gtk_window_get_size(window, &width_, &height_);
    gtk_window_get_position(window, &x_, &y_);
    in_bar_ = TRUE;
  }
  if (fullscreen_) gtk_window_unfullscreen(window);
  if (maximized_) gtk_window_unmaximize(window);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  GdkMonitor* monitor = MonitorOf(window);
  GdkRectangle area = {0, 0, kBarWidth + 2 * kMargin, 0};
  if (monitor != nullptr) gdk_monitor_get_workarea(monitor, &area);
  if (!std::isfinite(height) || height <= 0) height = 72;
  const gint width = MAX(1, MIN(kBarWidth, area.width - 2 * kMargin));
  const gint bar_height =
      MAX(1, MIN(static_cast<gint>(std::lround(height)), area.height));
  gtk_window_resize(window, width, bar_height);
  if (monitor != nullptr) {
    gtk_window_move(window, area.x + (area.width - width) / 2,
                    MAX(area.y, area.y + area.height - bar_height - kMargin));
  }
}

void BarWindow::Leave() {
  GtkWindow* window = this->window();
  if (window == nullptr || !in_bar_) return;
  in_bar_ = FALSE;
  gtk_window_set_keep_above(window, keep_above_);
  gtk_window_set_decorated(window, decorated_);
  gtk_window_resize(window, width_, height_);
  gtk_window_move(window, x_, y_);
  if (maximized_) gtk_window_maximize(window);
  if (fullscreen_) gtk_window_fullscreen(window);
}

void BarWindow::Focus(const gchar* activation_token) {
  GtkWindow* window = this->window();
  if (window == nullptr || hide_depth_ > 0) return;
  // A shortcut's activation token is what lets the compositor hand over
  // focus; without one GNOME may only mark the window as wanting attention.
  if (activation_token != nullptr) {
    gtk_window_set_startup_id(window, activation_token);
  }
  gtk_window_present(window);
}

void BarWindow::HideForCapture() {
  GtkWindow* window = this->window();
  if (hide_depth_++ > 0) return;
  if (window == nullptr || !gtk_widget_get_visible(GTK_WIDGET(window))) {
    hide_depth_ = 0;
    return;
  }
  was_active_ = gtk_window_is_active(window);
  gtk_widget_hide(GTK_WIDGET(window));
  gdk_display_flush(gtk_widget_get_display(GTK_WIDGET(window)));
}

void BarWindow::ShowAfterCapture() {
  if (hide_depth_ == 0) return;
  if (--hide_depth_ > 0) return;
  GtkWindow* window = this->window();
  if (window == nullptr) return;
  // Mapped again, the window takes focus back only if it had it, so neither
  // the user typing in the bar nor the app in front loses it.
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_widget_show(GTK_WIDGET(window));
  gtk_window_set_focus_on_map(window, TRUE);
  if (was_active_) gtk_window_present(window);
}

}  // namespace entoli_cephalon
