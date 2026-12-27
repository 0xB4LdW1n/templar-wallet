#include "my_application.h"

int main(int argc, char** argv) {
  g_autofree gchar* path = g_build_filename(g_get_home_dir(), ".templar-wallet", "endpoints", nullptr);
  g_autofree gchar* contents = nullptr;
  if (g_file_get_contents(path, &contents, nullptr, nullptr)) {
    g_auto(GStrv) lines = g_strsplit(contents, "\n", 4);
    const char* keys[] = {"TEMPLAR_ELECTRUM_URL", "TEMPLAR_LIQUID_ELECTRUM_URL", "TEMPLAR_PAYJOIN_OHTTP_RELAYS"};
    for (int i = 0; i < 3 && lines[i]; ++i) {
      if (*lines[i]) g_setenv(keys[i], lines[i], FALSE);
    }
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
