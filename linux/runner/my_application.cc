// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr const char* kDesktopFileOpenChannelName =
    "inknotes/desktop_file_open";
constexpr const char* kDesktopFileOpenMethodName = "openFiles";
constexpr const char* kDesktopFileOpenGetPendingMethodName = "getPendingFiles";
constexpr guint kMaxPendingOpenFiles = 256;

gchar* extract_file_path_or_uri(GFile* file) {
  if (file == nullptr) return nullptr;
  gchar* local_path = g_file_get_path(file);
  if (local_path != nullptr) {
    return local_path;
  }
  return g_file_get_uri(file);
}

}  // namespace

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* file_open_channel;
  gboolean file_open_channel_ready;
  GPtrArray* pending_open_files;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void window_destroy_cb(GtkWidget* widget, gpointer user_data) {
  (void)widget;
  MyApplication* self = MY_APPLICATION(user_data);
  self->window = nullptr;
  self->file_open_channel_ready = FALSE;
  if (self->pending_open_files != nullptr) {
    g_ptr_array_set_size(self->pending_open_files, 0);
  }
  if (self->file_open_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->file_open_channel, nullptr,
                                              nullptr, nullptr);
  }
  g_clear_object(&self->file_open_channel);
}

// Sets the GTK window icon from the bundled data/ directory, falling back
// safely to the desktop theme icon name if the file is unavailable.
static void apply_window_icon(GtkWindow* window) {
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path =
        g_build_filename(exe_dir, "data", "inknotes_icon_512.png", nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR)) {
      g_autoptr(GError) error = nullptr;
      if (gtk_window_set_icon_from_file(window, icon_path, &error)) {
        return;
      }
      g_warning("Failed to load window icon from %s: %s", icon_path,
                error != nullptr ? error->message : "unknown error");
    }
  }
  gtk_window_set_icon_name(window, "inknotes");
}

static void file_open_method_call_cb(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, kDesktopFileOpenGetPendingMethodName) == 0) {
    self->file_open_channel_ready = TRUE;
    g_autoptr(FlValue) result = fl_value_new_list();
    if (self->pending_open_files != nullptr) {
      for (guint i = 0; i < self->pending_open_files->len; ++i) {
        const gchar* path =
            static_cast<const gchar*>(g_ptr_array_index(self->pending_open_files, i));
        if (path != nullptr && path[0] != '\0') {
          fl_value_append_take(result, fl_value_new_string(path));
        }
      }
      g_ptr_array_set_size(self->pending_open_files, 0);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method,
              error != nullptr ? error->message : "unknown error");
  }
}

static void dispatch_open_files_to_dart(MyApplication* self,
                                        GFile** files,
                                        gint n_files) {
  if (files == nullptr || n_files <= 0) {
    return;
  }

  if (self->file_open_channel != nullptr && self->file_open_channel_ready) {
    g_autoptr(FlValue) args = fl_value_new_list();
    for (gint i = 0; i < n_files; ++i) {
      g_autofree gchar* path = extract_file_path_or_uri(files[i]);
      if (path != nullptr && path[0] != '\0') {
        fl_value_append_take(args, fl_value_new_string(path));
      }
    }

    if (fl_value_get_length(args) > 0) {
      fl_method_channel_invoke_method(self->file_open_channel,
                                      kDesktopFileOpenMethodName, args, nullptr,
                                      nullptr, nullptr);
    }
    return;
  }

  if (self->pending_open_files == nullptr) {
    self->pending_open_files = g_ptr_array_new_with_free_func(g_free);
  }
  for (gint i = 0; i < n_files; ++i) {
    if (self->pending_open_files->len >= kMaxPendingOpenFiles) {
      break;
    }
    gchar* path = extract_file_path_or_uri(files[i]);
    if (path != nullptr && path[0] != '\0') {
      g_ptr_array_add(self->pending_open_files, path);
    } else {
      g_free(path);
    }
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // Single-instance reuse: focus the existing primary window instead of
  // spawning a second Flutter engine.
  if (self->window != nullptr) {
    gtk_window_present(self->window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  gtk_window_set_title(window, "InkNotes");
  apply_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_clear_object(&self->file_open_channel);
  self->file_open_channel_ready = FALSE;
  self->file_open_channel = fl_method_channel_new(
      messenger, kDesktopFileOpenChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->file_open_channel, file_open_method_call_cb, self, nullptr);
  self->window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroy_cb), self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::open for both cold-start and warm-start file handoff.
static void my_application_open(GApplication* application,
                                GFile** files,
                                gint n_files,
                                const gchar* hint) {
  (void)hint;
  MyApplication* self = MY_APPLICATION(application);

  if (self->window == nullptr) {
    GPtrArray* paths = g_ptr_array_new();
    for (gint i = 0; i < n_files; ++i) {
      gchar* path = extract_file_path_or_uri(files[i]);
      if (path != nullptr && path[0] != '\0') {
        g_ptr_array_add(paths, path);
      } else {
        g_free(path);
      }
    }
    g_ptr_array_add(paths, nullptr);
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    self->dart_entrypoint_arguments =
        reinterpret_cast<char**>(g_ptr_array_free(paths, FALSE));

    my_application_activate(application);
    return;
  }

  gtk_window_present(self->window);
  dispatch_open_files_to_dart(self, files, n_files);
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  gchar** argv = *arguments;
  if (!g_application_get_is_remote(application) && argv != nullptr &&
      argv[0] != nullptr) {
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    self->dart_entrypoint_arguments = g_strdupv(argv + 1);
  }

  g_autoptr(GPtrArray) gfiles = g_ptr_array_new_with_free_func(g_object_unref);
  bool end_of_options = false;
  if (argv != nullptr && argv[0] != nullptr) {
    for (int i = 1; argv[i] != nullptr; ++i) {
      const gchar* arg = argv[i];
      if (!end_of_options && g_strcmp0(arg, "--") == 0) {
        end_of_options = true;
        continue;
      }
      if (!end_of_options && arg[0] == '-') {
        continue;
      }
      if (arg[0] == '\0') {
        continue;
      }
      g_ptr_array_add(gfiles, g_file_new_for_commandline_arg(arg));
    }
  }

  if (gfiles->len > 0) {
    g_application_open(application, reinterpret_cast<GFile**>(gfiles->pdata),
                       static_cast<gint>(gfiles->len), "");
  } else {
    g_application_activate(application);
  }

  *exit_status = 0;
  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->pending_open_files, g_ptr_array_unref);
  self->file_open_channel_ready = FALSE;
  if (self->file_open_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->file_open_channel, nullptr,
                                              nullptr, nullptr);
  }
  g_clear_object(&self->file_open_channel);
  self->window = nullptr;
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->dart_entrypoint_arguments = nullptr;
  self->window = nullptr;
  self->file_open_channel = nullptr;
  self->file_open_channel_ready = FALSE;
  self->pending_open_files = g_ptr_array_new_with_free_func(g_free);
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_OPEN, nullptr));
}
