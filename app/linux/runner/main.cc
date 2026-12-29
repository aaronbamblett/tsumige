#include <unistd.h>

#include <cstdio>

#include "my_application.h"

int main(int argc, char** argv) {
  int exit_status;
  {
    g_autoptr(MyApplication) app = my_application_new();
    exit_status = g_application_run(G_APPLICATION(app), argc, argv);
    if (my_application_has_exit_status(app)) {
      exit_status = my_application_get_exit_status(app);
    }
  }
  // Skip libc exit handlers: NVIDIA's EGL teardown races Flutter's raster thread.
  std::fflush(nullptr);
  _exit(exit_status);
}
