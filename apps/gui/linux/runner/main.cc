#include "my_application.h"

int main(int argc, char** argv) {
  g_autofree gchar* path = g_build_filename(g_get_home_dir(), ".templar-wallet", "endpoints", nullptr);
  g_autofree gchar* contents = nullptr;
  if (g_file_get_contents(path, &contents, nullptr, nullptr)) {
    g_auto(GStrv) lines = g_strsplit(contents, "\n", 4);
    if (g_strv_length(lines) >= 3 && *lines[2]) {
      g_setenv("TEMPLAR_PAYJOIN_OHTTP_RELAYS", lines[2], FALSE);
    }
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
