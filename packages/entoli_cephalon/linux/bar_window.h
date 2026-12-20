#ifndef ENTOLI_CEPHALON_LINUX_BAR_WINDOW_H_
#define ENTOLI_CEPHALON_LINUX_BAR_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

namespace entoli_cephalon {

// The main window as Cephalon's bar: undecorated, on top on X11, bottom
// centre of the monitor's work area, and hidden while a screenshot is taken.
class BarWindow {
 public:
  explicit BarWindow(FlPluginRegistrar* registrar);
  ~BarWindow();

  BarWindow(const BarWindow&) = delete;
  BarWindow& operator=(const BarWindow&) = delete;

  GtkWindow* window() const;

  void Enter(double height);
  void Leave();
  void Focus(const gchar* activation_token);
  void HideForCapture();
  void ShowAfterCapture();

 private:
  GdkMonitor* MonitorOf(GtkWindow* window) const;

  FlPluginRegistrar* registrar_;
  gboolean in_bar_ = FALSE;
  gint hide_depth_ = 0;
  gboolean was_active_ = FALSE;
  gboolean keep_above_ = FALSE;
  gboolean fullscreen_ = FALSE;
  // The window as it was before the bar.
  gint x_ = 0;
  gint y_ = 0;
  gint width_ = 0;
  gint height_ = 0;
  gboolean decorated_ = FALSE;
  gboolean maximized_ = FALSE;
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_LINUX_BAR_WINDOW_H_
