#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct PendingPlay {
  MyApplication* app;
  GApplicationCommandLine* cmdline;
  gchar* game_id;
};

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* app_instance_channel;
  gboolean window_requested;
  gboolean dart_ready;
  gboolean has_primary_exit_status;
  int primary_exit_status;
  guint pending_play_count;
  GQueue* queued_plays;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

enum class PlayArgResult {
  kNone,
  kPlay,
  kInvalid,
};

static PlayArgResult parse_play_arg(gchar* const* arguments,
                                    gchar** out_game_id) {
  if (out_game_id != nullptr) *out_game_id = nullptr;
  if (arguments == nullptr) return PlayArgResult::kNone;
  for (int i = 1; arguments[i] != nullptr; ++i) {
    if (g_strcmp0(arguments[i], "--play") == 0) {
      const gchar* id = arguments[i + 1];
      if (id == nullptr || id[0] == '\0') {
        return PlayArgResult::kInvalid;
      }
      if (out_game_id != nullptr) *out_game_id = g_strdup(id);
      return PlayArgResult::kPlay;
    }
    if (g_str_has_prefix(arguments[i], "--play=")) {
      const gchar* id = arguments[i] + 7;
      if (id[0] == '\0') {
        return PlayArgResult::kInvalid;
      }
      if (out_game_id != nullptr) *out_game_id = g_strdup(id);
      return PlayArgResult::kPlay;
    }
  }
  return PlayArgResult::kNone;
}

static FlValue* window_frame_state(GtkWidget* window) {
  const bool composited =
      GPOINTER_TO_INT(g_object_get_data(G_OBJECT(window), "tsumige-composited"));
  GdkWindow* gdk_window = gtk_widget_get_window(window);
  const GdkWindowState state = gdk_window != nullptr
      ? gdk_window_get_state(gdk_window) : static_cast<GdkWindowState>(0);
  const bool edge_to_edge =
      state & (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN);
  const bool tiled = state & (GDK_WINDOW_STATE_TILED |
                             GDK_WINDOW_STATE_TOP_TILED |
                             GDK_WINDOW_STATE_RIGHT_TILED |
                             GDK_WINDOW_STATE_BOTTOM_TILED |
                             GDK_WINDOW_STATE_LEFT_TILED);
  GtkStyleContext* context = gtk_widget_get_style_context(window);
  if (!composited || gdk_window == nullptr || edge_to_edge || tiled) {
    gtk_style_context_add_class(context, "tsumige-square");
  } else {
    gtk_style_context_remove_class(context, "tsumige-square");
  }
  FlValue* result = fl_value_new_map();
  fl_value_set_string_take(result, "rounded",
                           fl_value_new_bool(composited && gdk_window != nullptr &&
                                             !edge_to_edge && !tiled));
  fl_value_set_string_take(result, "outlined",
                           fl_value_new_bool(composited && gdk_window != nullptr &&
                                             !edge_to_edge));
  fl_value_set_string_take(result, "composited",
                           fl_value_new_bool(composited));
  GtkSettings* settings =
      gtk_settings_get_for_screen(gtk_widget_get_screen(window));
  gchar* decoration_layout = nullptr;
  g_object_get(settings, "gtk-decoration-layout", &decoration_layout, nullptr);
  fl_value_set_string_take(result, "decorationLayout",
                           fl_value_new_string(decoration_layout != nullptr
                                                   ? decoration_layout
                                                   : ""));
  g_free(decoration_layout);
  return result;
}

static void decoration_layout_changed(GtkSettings*,
                                      GParamSpec*,
                                      gpointer user_data) {
  GtkWidget* window = GTK_WIDGET(user_data);
  gpointer channel =
      g_object_get_data(G_OBJECT(window), "tsumige-frame-channel");
  if (channel == nullptr) return;
  g_autoptr(FlValue) state = window_frame_state(window);
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), "stateChanged",
                                  state, nullptr, nullptr, nullptr);
}

static gboolean window_state_changed(GtkWidget* window,
                                     GdkEventWindowState*,
                                     gpointer user_data) {
  g_autoptr(FlValue) state = window_frame_state(window);
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(user_data), "stateChanged",
                                  state, nullptr, nullptr, nullptr);
  return FALSE;
}

static void window_frame_method_call(FlMethodChannel*,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(method_call), "getState") == 0) {
    g_autoptr(FlValue) state = window_frame_state(GTK_WIDGET(user_data));
    fl_method_call_respond_success(method_call, state, nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

static void configure_composited_window(GtkWindow* window, GdkScreen* screen) {
  // An invisible custom titlebar retains GTK's CSD resize handles and shadow.
  gtk_window_set_titlebar(window, gtk_box_new(GTK_ORIENTATION_VERTICAL, 0));
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)),
                              "tsumige-window");
  // The 15px radius pairs with linux_window_frame.dart:_linuxWindowCornerRadius.
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css, R"(
    window.tsumige-window {
      background-color: transparent;
      background-image: none;
      border: none;
      border-radius: 15px;
      box-shadow: none;
    }
    window.tsumige-window decoration {
      background-color: transparent;
      background-image: none;
      border: none;
      border-radius: 15px;
      outline: none;
      box-shadow: 0 0 14px 5px rgba(0,0,0,.15),
                  0 0 5px 2px rgba(0,0,0,.10),
                  0 0 0 1px rgba(0,0,0,.05);
    }
    window.tsumige-window.tsumige-square,
    window.tsumige-window.tsumige-square decoration {
      border-radius: 0;
      box-shadow: none;
      outline: none;
    }
  )", -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      screen, GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
}

static void on_play_response(GObject* object,
                             GAsyncResult* result,
                             gpointer user_data) {
  PendingPlay* play = static_cast<PendingPlay*>(user_data);
  MyApplication* self = play->app;

  int exit_code = 1;
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result,
                                             &error);
  if (response != nullptr) {
    FlValue* value = fl_method_response_get_result(response, &error);
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
      exit_code = static_cast<int>(fl_value_get_int(value));
    } else if (error != nullptr) {
      g_warning("play('%s') returned error: %s", play->game_id, error->message);
    }
  } else if (error != nullptr) {
    g_warning("play('%s') channel error: %s", play->game_id, error->message);
  }

  g_application_command_line_set_exit_status(play->cmdline, exit_code);
  if (!g_application_command_line_get_is_remote(play->cmdline)) {
    self->primary_exit_status = exit_code;
    self->has_primary_exit_status = TRUE;
  }

  g_object_unref(play->cmdline);
  g_free(play->game_id);
  g_free(play);

  if (self->pending_play_count > 0) {
    self->pending_play_count--;
  }
  g_application_release(G_APPLICATION(self));

  const gboolean visible =
      self->window != nullptr &&
      gtk_widget_get_visible(GTK_WIDGET(self->window));
  if (self->pending_play_count == 0 && !self->window_requested && !visible) {
    g_application_quit(G_APPLICATION(self));
  }

  g_object_unref(self);
}

static void dispatch_play(MyApplication* self, PendingPlay* play) {
  play->app = MY_APPLICATION(g_object_ref(self));
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "gameId", fl_value_new_string(play->game_id));
  fl_method_channel_invoke_method(self->app_instance_channel, "play", args,
                                  nullptr, on_play_response, play);
}

static void enqueue_or_dispatch_play(MyApplication* self,
                                     GApplicationCommandLine* cmdline,
                                     const gchar* game_id) {
  PendingPlay* play = g_new0(PendingPlay, 1);
  play->cmdline = G_APPLICATION_COMMAND_LINE(g_object_ref(cmdline));
  play->game_id = g_strdup(game_id);

  g_application_hold(G_APPLICATION(self));
  self->pending_play_count++;

  if (self->dart_ready && self->app_instance_channel != nullptr) {
    dispatch_play(self, play);
  } else {
    g_queue_push_tail(self->queued_plays, play);
  }
}

static void app_instance_method_call(FlMethodChannel*,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (g_strcmp0(fl_method_call_get_name(method_call), "ready") == 0) {
    self->dart_ready = TRUE;
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "showWindow",
                             fl_value_new_bool(self->window_requested));
    fl_method_call_respond_success(method_call, result, nullptr);

    while (!g_queue_is_empty(self->queued_plays)) {
      PendingPlay* play =
          static_cast<PendingPlay*>(g_queue_pop_head(self->queued_plays));
      dispatch_play(self, play);
    }
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

static void on_window_show(GtkWidget*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->view != nullptr) {
    gtk_widget_grab_focus(GTK_WIDGET(self->view));
  }
}

static void on_window_hide(GtkWidget*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->window_requested = FALSE;
}

static void on_window_destroy(GtkWidget*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->window = nullptr;
  self->view = nullptr;
}

static void ensure_window_and_engine(MyApplication* self,
                                     gboolean show_window) {
  if (self->window != nullptr) return;

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->window = window;

  gtk_window_set_title(window, "Tsumige");
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  const bool composited = gdk_screen_is_composited(screen) && visual != nullptr;
  g_object_set_data(G_OBJECT(window), "tsumige-composited",
                    GINT_TO_POINTER(composited));
  if (composited) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
    configure_composited_window(window, screen);
  } else {
    gtk_window_set_decorated(window, FALSE);
  }

  gtk_window_set_default_size(window, 1280, 720);

  // Enforce the minimum window size through GtkWindow: window_manager sets
  // the hint on the GdkWindow, which GtkWindow then overrides, so it is
  // lost. Must match kMinWindowSize in desktop_window.dart.
  GdkGeometry geometry = {0};
  geometry.min_width = 1000;
  geometry.min_height = 640;
  gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE);

  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path =
        g_build_filename(exe_dir, "data", "tsumige-256.png", nullptr);
    gtk_window_set_icon_from_file(window, icon_path, nullptr);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  self->view = view;
  if (composited) {
    const GdkRGBA transparent_background = {0, 0, 0, 0};
    fl_view_set_background_color(view, &transparent_background);
  }
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();

  FlMethodChannel* frame_channel = fl_method_channel_new(
      messenger, "tsumige/linux_window_frame", FL_METHOD_CODEC(codec));
  g_object_set_data_full(G_OBJECT(window), "tsumige-frame-channel",
                         frame_channel, g_object_unref);
  fl_method_channel_set_method_call_handler(
      frame_channel, window_frame_method_call, window, nullptr);
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(window_state_changed), frame_channel);
  GtkSettings* settings = gtk_settings_get_for_screen(screen);
  g_signal_connect_object(settings, "notify::gtk-decoration-layout",
                          G_CALLBACK(decoration_layout_changed), window,
                          (GConnectFlags)0);

  self->app_instance_channel = fl_method_channel_new(
      messenger, "tsumige/app_instance", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->app_instance_channel, app_instance_method_call, self, nullptr);

  g_signal_connect_object(window, "show", G_CALLBACK(on_window_show), self,
                          (GConnectFlags)0);
  g_signal_connect_object(window, "hide", G_CALLBACK(on_window_hide), self,
                          (GConnectFlags)0);
  g_signal_connect_object(window, "destroy", G_CALLBACK(on_window_destroy),
                          self, (GConnectFlags)0);

  if (show_window) {
    gtk_widget_show(GTK_WIDGET(window));
    gtk_widget_grab_focus(GTK_WIDGET(view));
  } else {
    // Realise without mapping so FlView starts the Flutter engine with no window.
    gtk_widget_realize(GTK_WIDGET(window));
    gtk_widget_realize(GTK_WIDGET(view));
  }
}

static void present_or_show_window(MyApplication* self) {
  if (self->window == nullptr) return;
  if (gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    gtk_window_present(self->window);
    return;
  }
  if (self->dart_ready && self->app_instance_channel != nullptr) {
    fl_method_channel_invoke_method(self->app_instance_channel, "showWindow",
                                    nullptr, nullptr, nullptr, nullptr);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  self->window_requested = TRUE;
  if (self->window == nullptr) {
    ensure_window_and_engine(self, TRUE);
  } else {
    present_or_show_window(self);
  }
}

// Implements GApplication::command_line.
static gint my_application_command_line(GApplication* application,
                                        GApplicationCommandLine* cmdline) {
  MyApplication* self = MY_APPLICATION(application);
  gint argc = 0;
  gchar** argv = g_application_command_line_get_arguments(cmdline, &argc);
  g_autofree gchar* game_id = nullptr;
  const PlayArgResult parsed = parse_play_arg(argv, &game_id);
  g_strfreev(argv);

  if (parsed == PlayArgResult::kInvalid) {
    g_application_command_line_printerr(
        cmdline, "Usage: tsumige [--play <game-id>]\n");
    g_application_command_line_set_exit_status(cmdline, 2);
    return 2;
  }

  if (parsed == PlayArgResult::kPlay) {
    if (self->window == nullptr) {
      ensure_window_and_engine(self, FALSE);
    }
    enqueue_or_dispatch_play(self, cmdline, game_id);
    return 0;
  }

  self->window_requested = TRUE;
  if (self->window == nullptr) {
    ensure_window_and_engine(self, TRUE);
  } else {
    present_or_show_window(self);
  }
  g_application_command_line_set_exit_status(cmdline, 0);
  return 0;
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  if (parse_play_arg(*arguments, nullptr) == PlayArgResult::kInvalid) {
    g_printerr("Usage: tsumige [--play <game-id>]\n");
    *exit_status = 2;
    return TRUE;
  }

  // Fall back to non-unique if no session bus is available.
  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Session bus unavailable, starting standalone: %s",
              error->message);
    g_application_set_flags(
        application,
        static_cast<GApplicationFlags>(g_application_get_flags(application) |
                                       G_APPLICATION_NON_UNIQUE));
  }

  if (!g_application_get_is_remote(application)) {
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  }

  return G_APPLICATION_CLASS(my_application_parent_class)
      ->local_command_line(application, arguments, exit_status);
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // GTK3 on Wayland ignores non-GNOME button layouts unless it reads the portal.
  const bool set_portal = g_getenv("GTK_USE_PORTAL") == nullptr;
  if (set_portal) g_setenv("GTK_USE_PORTAL", "1", TRUE);
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  if (set_portal) g_unsetenv("GTK_USE_PORTAL");
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->queued_plays != nullptr) {
    while (!g_queue_is_empty(self->queued_plays)) {
      PendingPlay* play =
          static_cast<PendingPlay*>(g_queue_pop_head(self->queued_plays));
      g_application_command_line_set_exit_status(play->cmdline, 1);
      g_object_unref(play->cmdline);
      g_free(play->game_id);
      g_free(play);
      if (self->pending_play_count > 0) {
        self->pending_play_count--;
      }
      g_application_release(application);
    }
  }
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->app_instance_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->app_instance_channel,
                                              nullptr, nullptr, nullptr);
    g_clear_object(&self->app_instance_channel);
  }
  g_clear_pointer(&self->queued_plays, g_queue_free);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->queued_plays = g_queue_new();
}

gboolean my_application_has_exit_status(MyApplication* application) {
  return application->has_primary_exit_status;
}

int my_application_get_exit_status(MyApplication* application) {
  return application->primary_exit_status;
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
