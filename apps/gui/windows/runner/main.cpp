#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <fstream>
#include <filesystem>

#include <app_links/app_links_plugin_c_api.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // templar:// links: Windows starts a new process per link. When the wallet
  // is already running, hand the link to that instance and leave.
  if (::SendAppLinkToInstance()) {
    return EXIT_SUCCESS;
  }

  wchar_t root[MAX_PATH];
  DWORD length = GetEnvironmentVariableW(L"APPDATA", root, MAX_PATH);
  if (length && length < MAX_PATH) {
    std::ifstream input(std::filesystem::path(root) / ".templar-wallet" / "endpoints");
    std::string line;
    constexpr auto key = "TEMPLAR_PAYJOIN_OHTTP_RELAYS";
    if (std::getline(input, line) && std::getline(input, line) &&
        std::getline(input, line) && !line.empty() &&
        !GetEnvironmentVariableA(key, nullptr, 0)) {
      SetEnvironmentVariableA(key, line.c_str());
    }
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Templar Wallet", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
