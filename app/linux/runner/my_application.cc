#include "my_application.h"

#include <fcntl.h>
#include <flutter_linux/flutter_linux.h>
#include <unistd.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr const gchar* kPlayOwnerArg = "--play-owner";
constexpr guint kOwnerWaitTimeoutSeconds = 20;
constexpr guint kOwnerIdleTimeoutSeconds = 30;
constexpr guint kDartReadyTimeoutSeconds = 30;
constexpr const gchar* kPlayUsage =
    "Usage: tsumige [--background | --play <game-id> | --phone-play "
    "<width>x<height>]\n";
constexpr gint kMinPhoneDimension = 320;
constexpr gint kMaxPhoneDimension = 7680;
}  // namespace

struct PendingPlay {
  gint ref_count;
  gint64 request_id;
  GApplicationCommandLine* cmdline;
  gchar* game_id;
  gboolean is_phone;
  gint width;
  gint height;
  gboolean answered;
};

struct PlayCallData {
  MyApplication* app;
  PendingPlay* play;
};

struct FlushState;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* app_instance_channel;
  GCancellable* channel_cancellable;
  gboolean window_requested;
  gboolean resident;
  gboolean dart_ready;
  gboolean dart_ready_timed_out;
  gboolean owner_hold_active;
  guint owner_idle_timeout_id;
  guint dart_ready_timeout_id;
  guint pending_play_count;
  guint phone_game_count;
  FlushState* flush_state;
  gint64 next_play_request_id;
  GQueue* queued_plays;
  GHashTable* active_plays;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static PendingPlay* pending_play_ref(PendingPlay* play) {
  g_atomic_int_inc(&play->ref_count);
  return play;
}

static void pending_play_unref(PendingPlay* play) {
  if (g_atomic_int_dec_and_test(&play->ref_count)) {
    g_clear_object(&play->cmdline);
    g_free(play->game_id);
    g_free(play);
  }
}

struct PlayArgs {
  gboolean is_phone;
  gchar* game_id;
  gint width;
  gint height;
};

enum class PlayArgResult {
  kNone,
  kPlay,
  kPhonePlay,
  kInvalid,
};

static gboolean has_play_owner_arg(gchar* const* arguments) {
  if (arguments == nullptr) return FALSE;
  for (int i = 1; arguments[i] != nullptr; ++i) {
    if (g_strcmp0(arguments[i], kPlayOwnerArg) == 0) {
      return TRUE;
    }
  }
  return FALSE;
}

static gboolean has_background_arg(gchar* const* arguments) {
  if (arguments == nullptr) return FALSE;
  for (int i = 1; arguments[i] != nullptr; ++i) {
    if (g_strcmp0(arguments[i], "--background") == 0) return TRUE;
  }
  return FALSE;
}

static gboolean parse_phone_dimension(const gchar** cursor, gint* out) {
  const gchar* p = *cursor;
  if (!g_ascii_isdigit(*p)) return FALSE;
  gint value = 0;
  while (g_ascii_isdigit(*p)) {
    value = value * 10 + (*p - '0');
    if (value > kMaxPhoneDimension) return FALSE;
    ++p;
  }
  *cursor = p;
  *out = value;
  return value >= kMinPhoneDimension;
}

static gboolean parse_phone_size(const gchar* text, gint* width, gint* height) {
  const gchar* p = text;
  if (!parse_phone_dimension(&p, width) || *p != 'x') return FALSE;
  ++p;
  return parse_phone_dimension(&p, height) && *p == '\0';
}

static PlayArgResult parse_play_arg(gchar* const* arguments, PlayArgs* out) {
  if (out != nullptr) {
    out->is_phone = FALSE;
    out->game_id = nullptr;
    out->width = 0;
    out->height = 0;
  }
  if (arguments == nullptr) return PlayArgResult::kNone;
  PlayArgResult result = PlayArgResult::kNone;
  const gchar* value = nullptr;
  gint width = 0;
  gint height = 0;
  for (int i = 1; arguments[i] != nullptr; ++i) {
    const gchar* arg = arguments[i];
    const gboolean is_phone = g_strcmp0(arg, "--phone-play") == 0 ||
                              g_str_has_prefix(arg, "--phone-play=");
    const gboolean is_play =
        g_strcmp0(arg, "--play") == 0 || g_str_has_prefix(arg, "--play=");
    if (!is_phone && !is_play) continue;
    if (result != PlayArgResult::kNone) return PlayArgResult::kInvalid;

    const gchar* eq = g_strstr_len(arg, -1, "=");
    if (eq != nullptr) {
      value = eq + 1;
    } else if (arguments[i + 1] != nullptr) {
      value = arguments[++i];
    } else {
      return PlayArgResult::kInvalid;
    }
    if (is_phone) {
      if (!parse_phone_size(value, &width, &height)) {
        return PlayArgResult::kInvalid;
      }
      result = PlayArgResult::kPhonePlay;
    } else {
      if (value[0] == '\0') return PlayArgResult::kInvalid;
      result = PlayArgResult::kPlay;
    }
  }
  if (result == PlayArgResult::kNone || out == nullptr) return result;
  out->is_phone = result == PlayArgResult::kPhonePlay;
  if (out->is_phone) {
    out->width = width;
    out->height = height;
  } else {
    out->game_id = g_strdup(value);
  }
  return result;
}

static gboolean bus_name_has_owner(GDBusConnection* bus, const gchar* name) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner", g_variant_new("(s)", name),
      G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 5000, nullptr, &error);
  if (reply == nullptr) return FALSE;
  gboolean has_owner = FALSE;
  g_variant_get(reply, "(b)", &has_owner);
  return has_owner;
}

struct NameWaitState {
  GMainLoop* loop;
  gboolean appeared;
};

static void on_owner_name_appeared(GDBusConnection*,
                                   const gchar*,
                                   const gchar*,
                                   gpointer user_data) {
  auto* state = static_cast<NameWaitState*>(user_data);
  state->appeared = TRUE;
  g_main_loop_quit(state->loop);
}

static gboolean on_owner_wait_timeout(gpointer user_data) {
  auto* state = static_cast<NameWaitState*>(user_data);
  g_main_loop_quit(state->loop);
  return G_SOURCE_REMOVE;
}

static gboolean wait_for_bus_name(GDBusConnection* bus,
                                  const gchar* name,
                                  guint timeout_seconds) {
  GMainContext* ctx = g_main_context_new();
  g_main_context_push_thread_default(ctx);
  GMainLoop* loop = g_main_loop_new(ctx, FALSE);
  NameWaitState state = {loop, FALSE};

  const guint watch_id = g_bus_watch_name_on_connection(
      bus, name, G_BUS_NAME_WATCHER_FLAGS_NONE, on_owner_name_appeared, nullptr,
      &state, nullptr);
  GSource* timeout = g_timeout_source_new_seconds(timeout_seconds);
  g_source_set_callback(timeout, on_owner_wait_timeout, &state, nullptr);
  g_source_attach(timeout, ctx);

  g_main_loop_run(loop);

  g_source_destroy(timeout);
  g_source_unref(timeout);
  g_bus_unwatch_name(watch_id);
  g_main_loop_unref(loop);
  g_main_context_pop_thread_default(ctx);
  g_main_context_unref(ctx);
  return state.appeared;
}

// Async-signal-safe: runs in the forked grandchild before exec.
static void detach_owner_child_setup(gpointer) {
  setsid();
  const int devnull = open("/dev/null", O_RDONLY);
  if (devnull >= 0) {
    if (devnull != STDIN_FILENO) {
      dup2(devnull, STDIN_FILENO);
      close(devnull);
    }
  }
}

// Mirrors linuxAppImageRelaunchEnvironment in the Dart updater: drops AppImage variables and $APPDIR path entries.
static gboolean env_value_points_into_appdir(const gchar* app_dir,
                                             const gchar* value) {
  if (app_dir == nullptr || app_dir[0] == '\0' || value == nullptr ||
      value[0] == '\0') {
    return FALSE;
  }
  if (g_strcmp0(value, app_dir) == 0) return TRUE;
  g_autofree gchar* prefix = g_strconcat(app_dir, "/", nullptr);
  return g_str_has_prefix(value, prefix);
}

static gboolean is_colon_path_env_key(const gchar* key) {
  static constexpr const gchar* kKeys[] = {
      "LD_LIBRARY_PATH", "LD_PRELOAD",      "PATH",
      "XDG_DATA_DIRS",   "GTK_PATH",        "GSETTINGS_SCHEMA_DIR",
      "QT_PLUGIN_PATH",  "GI_TYPELIB_PATH", "GST_PLUGIN_PATH",
      "PYTHONPATH",      "PERLLIB",         nullptr,
  };
  for (const gchar* candidate : kKeys) {
    if (candidate != nullptr && g_strcmp0(key, candidate) == 0) return TRUE;
  }
  return FALSE;
}

static gchar* normalize_app_dir(const gchar* raw) {
  if (raw == nullptr || raw[0] == '\0') return nullptr;
  g_autofree gchar* copy = g_strdup(raw);
  gsize len = strlen(copy);
  while (len > 1 && copy[len - 1] == '/') copy[--len] = '\0';
  return g_steal_pointer(&copy);
}

static gchar** cleaned_owner_environment() {
  static constexpr const gchar* kStrippedKeys[] = {
      "APPIMAGE", "APPDIR",           "ARGV0",           "OWD",
      "APPIMAGE_COMMAND", "APPIMAGE_SILENT_INSTALL", nullptr,
  };
  g_autofree gchar* app_dir = normalize_app_dir(g_getenv("APPDIR"));
  gchar** env = g_get_environ();
  for (const gchar* stripped : kStrippedKeys) {
    if (stripped != nullptr) env = g_environ_unsetenv(env, stripped);
  }
  if (app_dir == nullptr) return env;
  g_auto(GStrv) names = g_listenv();
  for (gchar** n = names; *n != nullptr; ++n) {
    const gchar* value = g_environ_getenv(env, *n);
    if (value == nullptr || value[0] == '\0') continue;
    if (is_colon_path_env_key(*n)) {
      g_auto(GStrv) parts = g_strsplit(value, ":", -1);
      g_autoptr(GString) kept = g_string_new(nullptr);
      for (gchar** part = parts; *part != nullptr; ++part) {
        if ((*part)[0] == '\0' ||
            env_value_points_into_appdir(app_dir, *part)) {
          continue;
        }
        if (kept->len > 0) g_string_append_c(kept, ':');
        g_string_append(kept, *part);
      }
      if (kept->len == 0) {
        env = g_environ_unsetenv(env, *n);
      } else {
        env = g_environ_setenv(env, *n, kept->str, TRUE);
      }
    } else if (env_value_points_into_appdir(app_dir, value)) {
      env = g_environ_unsetenv(env, *n);
    }
  }
  return env;
}

// True when a user systemd manager accepts transient scopes, taking the background copy out of Sunshine's control group.
static gboolean user_scope_usable(gchar** env) {
  const gchar* probe_argv[] = {"systemd-run", "--user",  "--scope",
                               "--quiet",     "--collect", "--",
                               "true",        nullptr};
  gint status = 0;
  g_autoptr(GError) error = nullptr;
  if (!g_spawn_sync(nullptr, const_cast<gchar**>(probe_argv), env,
                    static_cast<GSpawnFlags>(G_SPAWN_STDOUT_TO_DEV_NULL |
                                            G_SPAWN_STDERR_TO_DEV_NULL |
                                            G_SPAWN_SEARCH_PATH_FROM_ENVP),
                    nullptr, nullptr, nullptr, nullptr,
                    &status, &error)) {
    return FALSE;
  }
  return g_spawn_check_wait_status(status, nullptr);
}

static gboolean spawn_direct_owner(const gchar* exe_path, gchar** env,
                                   GError** error) {
  const gchar* argv[] = {exe_path, kPlayOwnerArg, nullptr};
  return g_spawn_async(
      nullptr, const_cast<gchar**>(argv), env,
      static_cast<GSpawnFlags>(G_SPAWN_STDOUT_TO_DEV_NULL |
                               G_SPAWN_STDERR_TO_DEV_NULL),
      detach_owner_child_setup, nullptr, nullptr, error);
}

static gboolean spawn_background_owner(const gchar* argv0, GError** error) {
  g_autoptr(GPtrArray) argv = g_ptr_array_new_with_free_func(g_free);
  GSpawnFlags flags = static_cast<GSpawnFlags>(
      G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL);

  if (g_file_test("/.flatpak-info", G_FILE_TEST_EXISTS)) {
    // A sandboxed child dies with its caller, so start a host instance instead.
    flags = static_cast<GSpawnFlags>(flags | G_SPAWN_SEARCH_PATH);
    g_ptr_array_add(argv, g_strdup("flatpak-spawn"));
    g_ptr_array_add(argv, g_strdup("--host"));
    static constexpr const gchar* kDisplayVars[] = {
        "DISPLAY",
        "WAYLAND_DISPLAY",
        "GDK_BACKEND",
        "XDG_SESSION_TYPE",
        "XDG_CURRENT_DESKTOP",
    };
    for (const gchar* var : kDisplayVars) {
      const gchar* val = g_getenv(var);
      if (val != nullptr && val[0] != '\0') {
        g_ptr_array_add(argv, g_strdup_printf("--env=%s=%s", var, val));
      }
    }
    g_ptr_array_add(argv, g_strdup("flatpak"));
    g_ptr_array_add(argv, g_strdup("run"));
    const gchar* gdk_backend = g_getenv("GDK_BACKEND");
    if (gdk_backend != nullptr && gdk_backend[0] != '\0') {
      g_ptr_array_add(argv, g_strdup_printf("--env=GDK_BACKEND=%s",
                                            gdk_backend));
    }
    g_ptr_array_add(argv, g_strdup(APPLICATION_ID));
    g_ptr_array_add(argv, g_strdup(kPlayOwnerArg));
    g_ptr_array_add(argv, nullptr);
  } else {
    g_autofree gchar* exe_path = nullptr;
    const gchar* appimage = g_getenv("APPIMAGE");
    if (appimage != nullptr && g_path_is_absolute(appimage) &&
        g_file_test(appimage, G_FILE_TEST_IS_EXECUTABLE)) {
      exe_path = g_strdup(appimage);
    } else {
      exe_path = g_file_read_link("/proc/self/exe", nullptr);
      if (exe_path == nullptr && argv0 != nullptr && argv0[0] != '\0') {
        exe_path = g_strdup(argv0);
      }
    }
    if (exe_path == nullptr) {
      g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND,
                          "could not determine tsumige executable path");
      return FALSE;
    }
    g_auto(GStrv) env = cleaned_owner_environment();
    if (user_scope_usable(env)) {
      const gchar* scope_argv[] = {"systemd-run", "--user",  "--scope",
                                   "--quiet",     "--collect", "--",
                                   exe_path,      kPlayOwnerArg, nullptr};
      g_autoptr(GError) scope_error = nullptr;
      if (g_spawn_async(nullptr, const_cast<gchar**>(scope_argv), env,
                        static_cast<GSpawnFlags>(
                            flags | G_SPAWN_SEARCH_PATH_FROM_ENVP),
                        detach_owner_child_setup, nullptr, nullptr,
                        &scope_error)) {
        return TRUE;
      }
    }
    return spawn_direct_owner(exe_path, env, error);
  }

  return g_spawn_async(nullptr, reinterpret_cast<gchar**>(argv->pdata), nullptr,
                       flags, detach_owner_child_setup, nullptr, nullptr,
                       error);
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

static void release_owner_hold(MyApplication* self) {
  g_clear_handle_id(&self->owner_idle_timeout_id, g_source_remove);
  if (self->owner_hold_active) {
    self->owner_hold_active = FALSE;
    g_application_release(G_APPLICATION(self));
  }
}

static gboolean should_quit_after_play(MyApplication* self) {
  if (self->resident) return FALSE;
  const gboolean visible =
      self->window != nullptr &&
      gtk_widget_get_visible(GTK_WIDGET(self->window));
  return self->pending_play_count == 0 && self->phone_game_count == 0 &&
         !self->window_requested && !visible;
}

struct FlushState {
  MyApplication* app;
  guint timeout_id;
  gboolean completed;
  gint refs;
};

static void flush_state_unref(FlushState* state) {
  if (g_atomic_int_dec_and_test(&state->refs)) {
    g_object_unref(state->app);
    g_free(state);
  }
}

static void flush_finish(FlushState* state) {
  MyApplication* self = state->app;
  if (self->flush_state == state) self->flush_state = nullptr;
  const gboolean quit = should_quit_after_play(self);
  g_application_release(G_APPLICATION(self));
  if (quit) g_application_quit(G_APPLICATION(self));
}

static void on_flush_markers_response(GObject* object, GAsyncResult* result,
                                      gpointer user_data) {
  auto* state = static_cast<FlushState*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result,
                                             &error);
  if (state->timeout_id != 0) {
    g_source_remove(state->timeout_id);
    state->timeout_id = 0;
    flush_state_unref(state);
  }
  if (!state->completed) {
    state->completed = TRUE;
    flush_finish(state);
  }
  flush_state_unref(state);
}

static gboolean on_flush_markers_timeout(gpointer user_data) {
  auto* state = static_cast<FlushState*>(user_data);
  state->timeout_id = 0;
  if (!state->completed) {
    state->completed = TRUE;
    flush_finish(state);
  }
  flush_state_unref(state);
  return G_SOURCE_REMOVE;
}

static void clear_flush_timer(MyApplication* self) {
  FlushState* state = self->flush_state;
  if (state == nullptr || state->timeout_id == 0) return;
  g_source_remove(state->timeout_id);
  state->timeout_id = 0;
  flush_state_unref(state);
}

// The play's hold is gone, so hold until the flush decides.
static void maybe_quit_after_play(MyApplication* self) {
  if (!should_quit_after_play(self)) return;
  if (self->flush_state != nullptr) return;
  if (self->app_instance_channel == nullptr || !self->dart_ready) {
    g_application_quit(G_APPLICATION(self));
    return;
  }
  FlushState* state = g_new0(FlushState, 1);
  state->app = MY_APPLICATION(g_object_ref(self));
  state->refs = 2;
  self->flush_state = state;
  g_application_hold(G_APPLICATION(self));
  fl_method_channel_invoke_method(self->app_instance_channel, "flushMarkers",
                                  nullptr, self->channel_cancellable,
                                  on_flush_markers_response, state);
  state->timeout_id = g_timeout_add_seconds(3, on_flush_markers_timeout, state);
}

static gboolean on_owner_idle_timeout(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->owner_idle_timeout_id = 0;
  if (should_quit_after_play(self)) {
    release_owner_hold(self);
  }
  return G_SOURCE_REMOVE;
}

static void complete_pending_play(MyApplication* self,
                                  PendingPlay* play,
                                  int exit_code,
                                  gboolean allow_quit) {
  if (play->answered) return;
  play->answered = TRUE;

  pending_play_ref(play);
  if (self->queued_plays != nullptr) {
    g_queue_remove(self->queued_plays, play);
  }
  if (self->active_plays != nullptr) {
    g_hash_table_remove(self->active_plays, play);
  }

  if (play->cmdline != nullptr) {
    g_application_command_line_set_exit_status(play->cmdline, exit_code);
    g_clear_object(&play->cmdline);
  }

  if (self->pending_play_count > 0) {
    self->pending_play_count--;
  }
  g_application_release(G_APPLICATION(self));

  if (allow_quit) {
    maybe_quit_after_play(self);
  }

  pending_play_unref(play);
}

static void fail_all_pending_plays(MyApplication* self,
                                   int exit_code,
                                   gboolean allow_quit) {
  if (self->active_plays == nullptr ||
      g_hash_table_size(self->active_plays) == 0) {
    return;
  }
  g_autoptr(GPtrArray) snapshot = g_ptr_array_new_with_free_func(
      reinterpret_cast<GDestroyNotify>(pending_play_unref));
  GHashTableIter iter;
  gpointer key = nullptr;
  g_hash_table_iter_init(&iter, self->active_plays);
  while (g_hash_table_iter_next(&iter, &key, nullptr)) {
    g_ptr_array_add(snapshot,
                    pending_play_ref(static_cast<PendingPlay*>(key)));
  }
  for (guint i = 0; i < snapshot->len; ++i) {
    complete_pending_play(
        self, static_cast<PendingPlay*>(g_ptr_array_index(snapshot, i)),
        exit_code, allow_quit);
  }
}

static gboolean on_dart_ready_timeout(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->dart_ready_timeout_id = 0;
  if (self->dart_ready) return G_SOURCE_REMOVE;
  self->dart_ready_timed_out = TRUE;
  g_warning("Timed out waiting for Dart ready handshake");
  fail_all_pending_plays(self, 1, FALSE);
  if (!self->window_requested) {
    g_application_quit(G_APPLICATION(self));
  }
  return G_SOURCE_REMOVE;
}

static PendingPlay* find_active_play_by_id(MyApplication* self,
                                           gint64 request_id) {
  if (self->active_plays == nullptr) return nullptr;
  GHashTableIter iter;
  gpointer key = nullptr;
  g_hash_table_iter_init(&iter, self->active_plays);
  while (g_hash_table_iter_next(&iter, &key, nullptr)) {
    auto* play = static_cast<PendingPlay*>(key);
    if (play->request_id == request_id) return play;
  }
  return nullptr;
}

static const gchar* play_method(const PendingPlay* play) {
  return play->is_phone ? "phonePlay" : "play";
}

static void on_play_response(GObject* object,
                             GAsyncResult* result,
                             gpointer user_data) {
  PlayCallData* data = static_cast<PlayCallData*>(user_data);
  MyApplication* self = data->app;
  PendingPlay* play = data->play;
  g_free(data);

  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result,
                                             &error);
  if (!play->answered) {
    int exit_code = 1;
    if (response != nullptr) {
      FlValue* value = fl_method_response_get_result(response, &error);
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
        exit_code = static_cast<int>(fl_value_get_int(value));
      } else if (error != nullptr) {
        g_warning("%s returned error: %s", play_method(play), error->message);
      }
    } else if (error != nullptr &&
               !g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
      g_warning("%s channel error: %s", play_method(play), error->message);
    }
    complete_pending_play(self, play, exit_code, TRUE);
  }

  pending_play_unref(play);
  g_object_unref(self);
}

static void dispatch_play(MyApplication* self, PendingPlay* play) {
  if (play->answered) return;
  if (self->app_instance_channel == nullptr) {
    complete_pending_play(self, play, 1, TRUE);
    return;
  }
  PlayCallData* data = g_new0(PlayCallData, 1);
  data->app = MY_APPLICATION(g_object_ref(self));
  data->play = pending_play_ref(play);
  g_autoptr(FlValue) args = fl_value_new_map();
  if (play->is_phone) {
    fl_value_set_string_take(args, "width", fl_value_new_int(play->width));
    fl_value_set_string_take(args, "height", fl_value_new_int(play->height));
  } else {
    fl_value_set_string_take(args, "gameId",
                             fl_value_new_string(play->game_id));
  }
  fl_value_set_string_take(args, "requestId",
                           fl_value_new_int(play->request_id));
  fl_method_channel_invoke_method(self->app_instance_channel, play_method(play),
                                  args, self->channel_cancellable,
                                  on_play_response, data);
}

static void enqueue_or_dispatch_play(MyApplication* self,
                                     GApplicationCommandLine* cmdline,
                                     const PlayArgs* args) {
  PendingPlay* play = g_new0(PendingPlay, 1);
  play->ref_count = 1;
  play->request_id = ++self->next_play_request_id;
  play->cmdline = G_APPLICATION_COMMAND_LINE(g_object_ref(cmdline));
  play->game_id = g_strdup(args->game_id);
  play->is_phone = args->is_phone;
  play->width = args->width;
  play->height = args->height;

  g_hash_table_add(self->active_plays, play);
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
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "ready") == 0) {
    g_clear_handle_id(&self->dart_ready_timeout_id, g_source_remove);
    self->dart_ready = TRUE;
    self->dart_ready_timed_out = FALSE;
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "showWindow",
                             fl_value_new_bool(self->window_requested));
    fl_value_set_string_take(result, "background",
                             fl_value_new_bool(self->resident));
    fl_method_call_respond_success(method_call, result, nullptr);

    while (!g_queue_is_empty(self->queued_plays)) {
      PendingPlay* play =
          static_cast<PendingPlay*>(g_queue_pop_head(self->queued_plays));
      dispatch_play(self, play);
    }
    return;
  }
  if (g_strcmp0(method, "printError") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* id_val = fl_value_lookup_string(args, "requestId");
      FlValue* msg_val = fl_value_lookup_string(args, "message");
      if (id_val != nullptr &&
          fl_value_get_type(id_val) == FL_VALUE_TYPE_INT &&
          msg_val != nullptr &&
          fl_value_get_type(msg_val) == FL_VALUE_TYPE_STRING) {
        PendingPlay* play =
            find_active_play_by_id(self, fl_value_get_int(id_val));
        if (play != nullptr && !play->answered && play->cmdline != nullptr) {
          g_application_command_line_printerr(
              play->cmdline, "%s\n", fl_value_get_string(msg_val));
        }
      }
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  if (g_strcmp0(method, "setResident") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      self->resident = fl_value_get_bool(args) ? TRUE : FALSE;
      if (!self->resident) maybe_quit_after_play(self);
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  if (g_strcmp0(method, "phoneGameStarted") == 0) {
    self->phone_game_count++;
    g_application_hold(G_APPLICATION(self));
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  if (g_strcmp0(method, "phoneGameEnded") == 0) {
    if (self->phone_game_count > 0) {
      self->phone_game_count--;
      g_application_release(G_APPLICATION(self));
    }
    maybe_quit_after_play(self);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

static gboolean on_window_delete_event(GtkWidget* widget,
                                       GdkEvent*,
                                       gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->pending_play_count > 0 || self->phone_game_count > 0) {
    gtk_widget_hide(widget);
    return TRUE;
  }
  return FALSE;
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
  g_clear_handle_id(&self->dart_ready_timeout_id, g_source_remove);
  self->window = nullptr;
  self->view = nullptr;
  self->dart_ready = FALSE;
  if (self->channel_cancellable != nullptr) {
    g_cancellable_cancel(self->channel_cancellable);
    g_clear_object(&self->channel_cancellable);
  }
  if (self->app_instance_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->app_instance_channel,
                                              nullptr, nullptr, nullptr);
    g_clear_object(&self->app_instance_channel);
  }
  fail_all_pending_plays(self, 1, TRUE);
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

  self->dart_ready = FALSE;
  self->dart_ready_timed_out = FALSE;
  g_clear_object(&self->channel_cancellable);
  self->channel_cancellable = g_cancellable_new();

  self->app_instance_channel = fl_method_channel_new(
      messenger, "tsumige/app_instance", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->app_instance_channel, app_instance_method_call, self, nullptr);

  // After fl_register_plugins, so prevent-close wins and pending plays refuse destroy.
  g_signal_connect_object(window, "delete-event",
                          G_CALLBACK(on_window_delete_event), self,
                          (GConnectFlags)0);
  g_signal_connect_object(window, "show", G_CALLBACK(on_window_show), self,
                          (GConnectFlags)0);
  g_signal_connect_object(window, "hide", G_CALLBACK(on_window_hide), self,
                          (GConnectFlags)0);
  g_signal_connect_object(window, "destroy", G_CALLBACK(on_window_destroy),
                          self, (GConnectFlags)0);

  g_clear_handle_id(&self->dart_ready_timeout_id, g_source_remove);
  self->dart_ready_timeout_id = g_timeout_add_seconds(
      kDartReadyTimeoutSeconds, on_dart_ready_timeout, self);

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

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  self->window_requested = TRUE;
  if (self->window == nullptr) {
    ensure_window_and_engine(self, TRUE);
  } else {
    present_or_show_window(self);
  }
  release_owner_hold(self);
}

static gint my_application_command_line(GApplication* application,
                                        GApplicationCommandLine* cmdline) {
  MyApplication* self = MY_APPLICATION(application);
  gint argc = 0;
  gchar** argv = g_application_command_line_get_arguments(cmdline, &argc);
  const gboolean is_owner = has_play_owner_arg(argv);
  const gboolean is_background = has_background_arg(argv);
  PlayArgs play = {};
  const PlayArgResult parsed = parse_play_arg(argv, &play);
  g_autofree gchar* game_id = play.game_id;
  g_strfreev(argv);

  if (parsed == PlayArgResult::kInvalid) {
    g_application_command_line_printerr(cmdline, "%s", kPlayUsage);
    g_application_command_line_set_exit_status(cmdline, 2);
    return 2;
  }

  if (is_background && parsed != PlayArgResult::kNone) {
    g_application_command_line_printerr(cmdline, "%s", kPlayUsage);
    g_application_command_line_set_exit_status(cmdline, 2);
    return 2;
  }

  if (is_background) {
    if (g_application_command_line_get_is_remote(cmdline)) {
      g_application_command_line_set_exit_status(cmdline, 0);
      return 0;
    }
    self->resident = TRUE;
    if (self->window == nullptr) {
      ensure_window_and_engine(self, FALSE);
    }
    g_application_command_line_set_exit_status(cmdline, 0);
    return 0;
  }

  if (is_owner) {
    if (!g_application_command_line_get_is_remote(cmdline) &&
        !self->owner_hold_active && self->pending_play_count == 0 &&
        !self->window_requested && self->window == nullptr) {
      self->owner_hold_active = TRUE;
      g_application_hold(application);
      self->owner_idle_timeout_id = g_timeout_add_seconds(
          kOwnerIdleTimeoutSeconds, on_owner_idle_timeout, self);
    }
    g_application_command_line_set_exit_status(cmdline, 0);
    return 0;
  }

  if (parsed == PlayArgResult::kPlay || parsed == PlayArgResult::kPhonePlay) {
    if (self->dart_ready_timed_out && !self->dart_ready) {
      g_application_command_line_set_exit_status(cmdline, 1);
      return 1;
    }
    if (self->window == nullptr) {
      ensure_window_and_engine(self, FALSE);
    }
    enqueue_or_dispatch_play(self, cmdline, &play);
    release_owner_hold(self);
    return 0;
  }

  self->window_requested = TRUE;
  if (self->window == nullptr) {
    ensure_window_and_engine(self, TRUE);
  } else {
    present_or_show_window(self);
  }
  release_owner_hold(self);
  g_application_command_line_set_exit_status(cmdline, 0);
  return 0;
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  const PlayArgResult parsed = parse_play_arg(*arguments, nullptr);
  if (parsed == PlayArgResult::kInvalid) {
    g_printerr("%s", kPlayUsage);
    *exit_status = 2;
    return TRUE;
  }

  if (has_play_owner_arg(*arguments)) {
    g_autoptr(GError) error = nullptr;
    if (!g_application_register(application, nullptr, &error)) {
      g_printerr("tsumige: could not register background instance: %s\n",
                 error != nullptr ? error->message : "unknown error");
      *exit_status = 1;
      return TRUE;
    }
    if (g_application_get_is_remote(application)) {
      *exit_status = 0;
      return TRUE;
    }
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    return G_APPLICATION_CLASS(my_application_parent_class)
        ->local_command_line(application, arguments, exit_status);
  }

  if (has_background_arg(*arguments)) {
    if (parsed != PlayArgResult::kNone) {
      g_printerr("%s", kPlayUsage);
      *exit_status = 2;
      return TRUE;
    }
    g_autoptr(GError) bg_error = nullptr;
    if (!g_application_register(application, nullptr, &bg_error)) {
      g_warning("Session bus unavailable, starting standalone: %s",
                bg_error->message);
      g_application_set_flags(
          application,
          static_cast<GApplicationFlags>(g_application_get_flags(application) |
                                         G_APPLICATION_NON_UNIQUE));
    }
    if (g_application_get_is_remote(application)) {
      *exit_status = 0;
      return TRUE;
    }
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    return G_APPLICATION_CLASS(my_application_parent_class)
        ->local_command_line(application, arguments, exit_status);
  }

  if (parsed == PlayArgResult::kPlay || parsed == PlayArgResult::kPhonePlay) {
    g_application_set_flags(
        application,
        static_cast<GApplicationFlags>(g_application_get_flags(application) |
                                       G_APPLICATION_IS_LAUNCHER));
    g_autoptr(GError) bus_error = nullptr;
    g_autoptr(GDBusConnection) bus =
        g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &bus_error);
    if (bus == nullptr) {
      g_printerr("tsumige: could not connect to the session bus: %s\n",
                 bus_error != nullptr ? bus_error->message : "unknown error");
      *exit_status = 1;
      return TRUE;
    }
    if (!bus_name_has_owner(bus, APPLICATION_ID)) {
      g_autoptr(GError) spawn_error = nullptr;
      const gchar* argv0 = (*arguments != nullptr) ? (*arguments)[0] : nullptr;
      if (!spawn_background_owner(argv0, &spawn_error)) {
        g_printerr("tsumige: could not start background instance: %s\n",
                   spawn_error != nullptr ? spawn_error->message
                                          : "unknown error");
        *exit_status = 1;
        return TRUE;
      }
      if (!wait_for_bus_name(bus, APPLICATION_ID, kOwnerWaitTimeoutSeconds)) {
        g_printerr("tsumige: timed out waiting for background instance\n");
        *exit_status = 1;
        return TRUE;
      }
    }
    return G_APPLICATION_CLASS(my_application_parent_class)
        ->local_command_line(application, arguments, exit_status);
  }

  // Normal start: fall back to non-unique if no session bus is available.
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

static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  g_clear_handle_id(&self->dart_ready_timeout_id, g_source_remove);
  clear_flush_timer(self);
  release_owner_hold(self);
  while (self->phone_game_count > 0) {
    self->phone_game_count--;
    g_application_release(G_APPLICATION(self));
  }
  fail_all_pending_plays(self, 1, FALSE);
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_handle_id(&self->dart_ready_timeout_id, g_source_remove);
  g_clear_handle_id(&self->owner_idle_timeout_id, g_source_remove);
  clear_flush_timer(self);
  if (self->channel_cancellable != nullptr) {
    g_cancellable_cancel(self->channel_cancellable);
    g_clear_object(&self->channel_cancellable);
  }
  if (self->app_instance_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->app_instance_channel,
                                              nullptr, nullptr, nullptr);
    g_clear_object(&self->app_instance_channel);
  }
  g_clear_pointer(&self->queued_plays, g_queue_free);
  g_clear_pointer(&self->active_plays, g_hash_table_unref);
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
  self->active_plays = g_hash_table_new_full(
      g_direct_hash, g_direct_equal,
      reinterpret_cast<GDestroyNotify>(pending_play_unref), nullptr);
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
