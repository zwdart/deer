#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // deer 的标题栏完全由 Flutter 绘制（window_manager 隐藏系统装饰）。
  // 不要设置 GtkHeaderBar：头部栏会让 GTK 在窗口内保留 CSD 阴影边距，
  // Flutter 视图会比 X 窗口小一圈，圆角透明后表现为内容外的一圈空隙。
  gtk_window_set_title(window, "deer");

  // 默认尺寸必须和 Dart 侧 WindowOptions.size 一致（见
  // lib/services/desktop_service.dart）：窗口映射时 WM 先按这里的默认尺寸
  // 发一次 configure，若比最终尺寸大，就会出现「先宽一截、再缩回去」的闪跳。
  // 标题栏同样：Linux 全由 Flutter 自绘，这里提前去掉系统装饰，
  // 避免映射后 window_manager 再移除装饰造成的第二次跳变。
  gtk_window_set_default_size(window, 1010, 780);
  gtk_window_set_decorated(window, FALSE);
  // 先按居中提示摆好，映射瞬间就和 window_manager 的 center 落点接近，
  // 避免窗口先出现在 WM 的默认位置、随后被移到屏幕中央。
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);

  // 让窗口圆角之外的像素透出桌面：X11 需要合成器 + RGBA visual，
  // Wayland 的合成器天然支持 alpha。无合成器时退回不透明背景。
  gboolean transparent_window = TRUE;
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
#ifdef GDK_WINDOWING_X11
  GdkScreen* rgba_screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(rgba_screen)) {
    GdkVisual* visual = gdk_screen_is_composited(rgba_screen)
                            ? gdk_screen_get_rgba_visual(rgba_screen)
                            : nullptr;
    if (visual != nullptr) {
      gtk_widget_set_visual(GTK_WIDGET(window), visual);
    } else {
      transparent_window = FALSE;
    }
  }
#endif

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // 透明背景让 Dart 侧 ClipRRect 的圆角外区域显示桌面。
  gdk_rgba_parse(&background_color,
                 transparent_window ? "#00000000" : "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
