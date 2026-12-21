#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Default logical window size. It is clamped to the work area of the primary
// monitor so the window always fits on small laptop screens.
constexpr int kDefaultWindowWidth = 1280;
constexpr int kDefaultWindowHeight = 720;

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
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

  // Size and center the window in the primary monitor's work area.
  // Win32Window::Create() treats the origin and size as logical pixels and
  // scales them by the monitor DPI, so the work area is converted to logical
  // pixels before clamping and centering.
  const POINT primary_point = {0, 0};
  const HMONITOR monitor =
      MonitorFromPoint(primary_point, MONITOR_DEFAULTTOPRIMARY);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale_factor = (dpi > 0 ? dpi : 96) / 96.0;

  RECT work_area{0, 0, kDefaultWindowWidth, kDefaultWindowHeight};
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (monitor != nullptr && GetMonitorInfo(monitor, &monitor_info)) {
    work_area = monitor_info.rcWork;
  }

  const int work_width =
      static_cast<int>((work_area.right - work_area.left) / scale_factor);
  const int work_height =
      static_cast<int>((work_area.bottom - work_area.top) / scale_factor);
  const int work_left = static_cast<int>(work_area.left / scale_factor);
  const int work_top = static_cast<int>(work_area.top / scale_factor);

  const int width = std::max(1, std::min(kDefaultWindowWidth, work_width));
  const int height = std::max(1, std::min(kDefaultWindowHeight, work_height));
  const int left = std::max(0, work_left + (work_width - width) / 2);
  const int top = std::max(0, work_top + (work_height - height) / 2);

  Win32Window::Point origin(static_cast<unsigned int>(left),
                            static_cast<unsigned int>(top));
  Win32Window::Size size(static_cast<unsigned int>(width),
                         static_cast<unsigned int>(height));
  if (!window.Create(L"posarus", origin, size)) {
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
