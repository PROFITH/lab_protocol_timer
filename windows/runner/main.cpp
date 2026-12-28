#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <iostream>
#include <memory>
#include <string>
#include <vector>

#include "crash_report.h"
#include "flutter_window.h"
#include "utils.h"
#include "multi_window_manager/multi_window_manager_plugin.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // First of all, so that a failure at any later point leaves a report.
  InstallCrashReporter();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);

  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);

  if (!window.Create(L"Lab Protocol Timer", origin, size)) {
    // Dart is not running, so nothing else would say why nothing opens.
    LogNativeError(
        "No se pudo abrir la app: el motor de Flutter no arranc\xc3\xb3 "
        "(faltan archivos de la instalaci\xc3\xb3n o est\xc3\xa1n da\xc3\xb1"
        "ados)");
    // Without a message when nobody is there to close it (self-test).
    if (::GetEnvironmentVariableW(L"LPT_SELFTEST", nullptr, 0) == 0) {
      std::wstring message =
          L"Lab Protocol Timer no se ha podido abrir.\n\n"
          L"Vuelve a instalar la aplicaci\u00f3n. Si sigue sin abrirse, "
          L"env\u00eda el registro de esta carpeta:\n";
      message += LogDirectory();
      ::MessageBoxW(nullptr, message.c_str(), L"Lab Protocol Timer",
                    MB_OK | MB_ICONERROR);
    }
    return EXIT_FAILURE;
  }

  // IMPORTANT:
  // MultiWindowManager manages application lifetime when multiple
  // windows are open.
  window.SetQuitOnClose(false);

  // ------------------------------------------------------------------
  // MultiWindowManager: create secondary Flutter windows
  // ------------------------------------------------------------------

  MultiWindowManagerPluginSetWindowCreatedCallback(
      [](std::vector<std::string> command_line_arguments) {
        flutter::DartProject project(L"data");

        project.set_dart_entrypoint_arguments(
            std::move(command_line_arguments));

        auto window = std::make_shared<FlutterWindow>(project);

        Win32Window::Point origin(50, 50);
        Win32Window::Size size(1280, 720);

        if (!window->Create(L"Lab Protocol Timer", origin, size)) {
          std::cerr << "[NATIVE] Failed to create secondary window"
                    << std::endl;
          LogNativeError("No se pudo crear una segunda ventana de la app");
          return std::shared_ptr<FlutterWindow>();
        }

        window->SetQuitOnClose(false);

        std::cerr << "[NATIVE] Secondary window created successfully"
                  << std::endl;

        return window;
      });

  ::MSG msg;

  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // The loop ends when Dart asks the window plugin to quit, which only posts
  // WM_QUIT: every window and both Flutter engines are still alive. By then
  // the session is saved and the Research Monitor has released the camera
  // and Bluetooth (_close() in lib/main.dart), so the process ends here.
  // Leaving it to the destructors tore the engines down in an order that
  // crashed on every exit, and the monitor's would only run once Windows has
  // already stopped its threads.
  const UINT exit_code = static_cast<UINT>(msg.wParam);
  ::TerminateProcess(::GetCurrentProcess(), exit_code);

  return static_cast<int>(exit_code);
}
