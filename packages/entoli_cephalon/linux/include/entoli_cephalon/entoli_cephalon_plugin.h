#ifndef ENTOLI_CEPHALON_PLUGIN_H_
#define ENTOLI_CEPHALON_PLUGIN_H_

// Cephalon's GTK half: the bar, the monitors, and screenshots as JPEGs, over
// the channel agent_chat/cephalon_linux.

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

#ifdef FLUTTER_PLUGIN_IMPL
#define FLUTTER_PLUGIN_EXPORT __attribute__((visibility("default")))
#else
#define FLUTTER_PLUGIN_EXPORT
#endif

FLUTTER_PLUGIN_EXPORT void entoli_cephalon_plugin_register_with_registrar(
    FlPluginRegistrar* registrar);

G_END_DECLS

#endif  // ENTOLI_CEPHALON_PLUGIN_H_
