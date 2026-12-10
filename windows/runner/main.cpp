#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <app_links/app_links_plugin_c_api.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Custom URL scheme the browser uses to hand the OAuth callback back to this
// app. Must match GoogleAuthConfig.desktopDeepLink in Dart, the scheme the
// web/authsucess bridge page forwards to, and the Supabase Redirect URLs list.
constexpr const wchar_t kUrlScheme[] = L"com.avdok.artimsinfotech";

// Must match kWindowClassName in win32_window.cpp and the title passed to
// window.Create() below, so a second instance can find the first one.
constexpr const wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr const wchar_t kWindowTitle[] = L"Avdok Desktop";

// Existence of this mutex means another instance already owns the UI.
constexpr const wchar_t kSingleInstanceMutex[] = L"Avdok_SingleInstance_Mutex";

// Registers the custom URL scheme under HKEY_CURRENT_USER.
//
// macOS gets this declaratively from CFBundleURLTypes in Info.plist. Windows has
// no manifest equivalent, so the keys must be written at runtime. HKCU needs no
// elevation, and rewriting the command on every launch keeps the registration
// pointing at the build actually being run - important in development, where the
// exe moves between debug and release output directories.
//
// A production installer should write the same keys under HKEY_LOCAL_MACHINE so
// the association covers all users and does not depend on a first launch.
void RegisterUrlScheme() {
  wchar_t exe_path[MAX_PATH];
  const DWORD length = ::GetModuleFileName(nullptr, exe_path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return;  // Missing or truncated path; skip rather than register garbage.
  }

  const std::wstring key_path =
      std::wstring(L"Software\\Classes\\") + kUrlScheme;

  HKEY key = nullptr;
  if (::RegCreateKeyEx(HKEY_CURRENT_USER, key_path.c_str(), 0, nullptr,
                       REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                       nullptr) != ERROR_SUCCESS) {
    return;
  }
  const std::wstring description = std::wstring(L"URL:") + kWindowTitle;
  ::RegSetValueEx(
      key, nullptr, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(description.c_str()),
      static_cast<DWORD>((description.size() + 1) * sizeof(wchar_t)));
  // The presence of "URL Protocol" (even empty) is what marks this key as a
  // launchable protocol handler.
  ::RegSetValueEx(key, L"URL Protocol", 0, REG_SZ,
                  reinterpret_cast<const BYTE*>(L""), sizeof(wchar_t));
  ::RegCloseKey(key);

  // "%1" stays quoted: the callback URL contains characters the shell would
  // otherwise treat as argument separators, and app_links requires the whole
  // URL to arrive as a single argv[1].
  const std::wstring command = L"\"" + std::wstring(exe_path) + L"\" \"%1\"";
  const std::wstring command_key = key_path + L"\\shell\\open\\command";
  if (::RegCreateKeyEx(HKEY_CURRENT_USER, command_key.c_str(), 0, nullptr,
                       REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                       nullptr) != ERROR_SUCCESS) {
    return;
  }
  ::RegSetValueEx(key, nullptr, 0, REG_SZ,
                  reinterpret_cast<const BYTE*>(command.c_str()),
                  static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  ::RegCloseKey(key);
}

// Hands the deep link this process was launched with to the already-running
// instance and raises its window. Returns true when the handoff happened and
// this process should exit.
bool ForwardToRunningInstance() {
  HWND window = ::FindWindow(kWindowClass, kWindowTitle);
  if (window == nullptr) {
    // Mutex is held but no window exists yet (the first instance is still
    // starting up). Fall through and run normally rather than dropping the
    // callback entirely.
    return false;
  }

  // Reads this process's own argv[1] and posts it to the target window, where
  // the app_links plugin surfaces it on its event channel. supabase_flutter
  // listens there and completes the session exchange.
  SendAppLink(window);

  if (::IsIconic(window)) {
    ::ShowWindow(window, SW_RESTORE);
  }
  ::SetForegroundWindow(window);
  return true;
}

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

  RegisterUrlScheme();

  // Windows launches a brand-new process for every "com.avdok...://" hit, unlike
  // macOS which delivers the URL into the running app. Without this handoff the
  // OAuth callback would open a second window holding the session while the
  // original sat on its "waiting for Google" dialog forever.
  HANDLE instance_mutex = ::CreateMutex(nullptr, TRUE, kSingleInstanceMutex);
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (ForwardToRunningInstance()) {
      ::CloseHandle(instance_mutex);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1600, 960);
  if (!window.Create(kWindowTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_mutex != nullptr) {
    ::ReleaseMutex(instance_mutex);
    ::CloseHandle(instance_mutex);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
