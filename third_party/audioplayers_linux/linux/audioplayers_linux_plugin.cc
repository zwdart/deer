#include "include/audioplayers_linux/audioplayers_linux_plugin.h"

#include <flutter_linux/flutter_linux.h>

#define AUDIOPLAYERS_LINUX_PLUGIN(obj)                                     \
  (G_TYPE_CHECK_INSTANCE_CAST((obj), audioplayers_linux_plugin_get_type(), \
                              AudioplayersLinuxPlugin))

struct _AudioplayersLinuxPlugin {
  GObject parent_instance;
};

G_DEFINE_TYPE(AudioplayersLinuxPlugin,
              audioplayers_linux_plugin,
              g_object_get_type())

static void audioplayers_linux_plugin_dispose(GObject* object) {
  G_OBJECT_CLASS(audioplayers_linux_plugin_parent_class)->dispose(object);
}

static void audioplayers_linux_plugin_class_init(
    AudioplayersLinuxPluginClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = audioplayers_linux_plugin_dispose;
}

static void audioplayers_linux_plugin_init(AudioplayersLinuxPlugin* self) {}

void audioplayers_linux_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  // Intentionally registers no method channels. On Linux deer never calls
  // audioplayers, and this keeps the build independent of GStreamer.
  AudioplayersLinuxPlugin* plugin =
      AUDIOPLAYERS_LINUX_PLUGIN(g_object_new(
          audioplayers_linux_plugin_get_type(), nullptr));
  g_object_unref(plugin);
}
