#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <shlobj.h>

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

std::optional<std::wstring> ReadEnvironmentVariable(const wchar_t* name) {
  SetLastError(ERROR_SUCCESS);
  const DWORD size = GetEnvironmentVariableW(name, nullptr, 0);
  if (size == 0) {
    if (GetLastError() == ERROR_SUCCESS) return std::wstring();
    return std::nullopt;
  }
  std::wstring value(size, L'\0');
  const DWORD written = GetEnvironmentVariableW(name, value.data(), size);
  if (written >= size) return std::nullopt;
  value.resize(written);
  return value;
}

std::wstring JoinPath(std::wstring directory, const wchar_t* child) {
  if (directory.empty() || directory.back() != L'\\') directory += L'\\';
  return directory + child;
}

std::wstring ResolveDataDirectory() {
  const auto configured = ReadEnvironmentVariable(L"NAUTERM_DATA_DIR");
  if (configured && !configured->empty()) return *configured;

  const auto home = ReadEnvironmentVariable(L"USERPROFILE").value_or(L".");
  const auto roaming = ReadEnvironmentVariable(L"APPDATA").value_or(
      JoinPath(home, L"AppData\\Roaming"));
  return JoinPath(roaming, L"Nauterm");
}

std::wstring NormalizeDirectory(const std::filesystem::path& directory) {
  std::error_code error;
  const auto absolute = std::filesystem::absolute(directory, error);
  const auto& path = error ? directory : absolute;
  auto normalized = std::filesystem::weakly_canonical(path, error);
  if (error) normalized = path.lexically_normal();
  if (!normalized.has_filename() && normalized.has_relative_path()) {
    normalized = normalized.parent_path();
  }
  return normalized.make_preferred().native();
}

std::wstring InstanceSuffix() {
  const auto directory = NormalizeDirectory(ResolveDataDirectory());
  // Keep the existing default receiver available during a rolling upgrade.
  PWSTR windows_roaming = nullptr;
  const HRESULT result = SHGetKnownFolderPath(
      FOLDERID_RoamingAppData, KF_FLAG_DONT_VERIFY, nullptr, &windows_roaming);
  const bool is_default =
      SUCCEEDED(result) && windows_roaming != nullptr &&
      directory == NormalizeDirectory(JoinPath(windows_roaming, L"Nauterm"));
  CoTaskMemFree(windows_roaming);
  if (is_default) return {};

  // Hash the normalized UTF-16 path into the same short name in every process.
  std::uint64_t hash = 14695981039346656037ULL;
  for (const wchar_t character : directory) {
    hash ^= static_cast<std::uint64_t>(character);
    hash *= 1099511628211ULL;
  }
  return L"." + std::to_wstring(hash);
}

bool ForwardConnectionUris(const std::vector<std::string>& arguments,
                           const wchar_t* window_class) {
  HWND existing = nullptr;
  // Another process can still be creating its hidden runner window.
  for (int attempt = 0; attempt < 50 && existing == nullptr; ++attempt) {
    existing = FindWindowW(window_class, L"nauterm");
    if (existing == nullptr) Sleep(100);
  }
  if (existing == nullptr) return false;
  DWORD process_id = 0;
  GetWindowThreadProcessId(existing, &process_id);
  AllowSetForegroundWindow(process_id);
  bool sent_uri = false;
  for (const auto& argument : arguments) {
    if (argument.find("://") == std::string::npos) continue;
    if (argument.size() >= 65536) return false;
    COPYDATASTRUCT data{};
    data.dwData = FlutterWindow::kConnectionUriMessage;
    data.cbData = static_cast<DWORD>(argument.size() + 1);
    data.lpData = const_cast<char*>(argument.c_str());
    DWORD_PTR result = 0;
    if (!SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                             reinterpret_cast<LPARAM>(&data),
                             SMTO_ABORTIFHUNG | SMTO_BLOCK, 5000, &result) ||
        result == FALSE) return false;
    sent_uri = true;
  }
  if (sent_uri) return true;
  char empty[] = "";
  COPYDATASTRUCT data{FlutterWindow::kConnectionUriMessage, 1, empty};
  DWORD_PTR result = 0;
  return SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                            reinterpret_cast<LPARAM>(&data),
                            SMTO_ABORTIFHUNG | SMTO_BLOCK, 5000, &result) &&
         result != FALSE;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const auto arguments = GetCommandLineArguments();
  const auto suffix = InstanceSuffix();
  const auto mutex_name = L"Local\\com.korvect.nauterm.instance" + suffix;
  const auto window_class = L"FLUTTER_RUNNER_WIN32_WINDOW" + suffix;
  SetLastError(ERROR_SUCCESS);
  HANDLE instance_mutex = CreateMutexW(nullptr, FALSE, mutex_name.c_str());
  if (instance_mutex == nullptr) return EXIT_FAILURE;
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    const bool forwarded = ForwardConnectionUris(arguments, window_class.c_str());
    CloseHandle(instance_mutex);
    return forwarded ? EXIT_SUCCESS : EXIT_FAILURE;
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

  project.set_dart_entrypoint_arguments(arguments);

  FlutterWindow window(project, false);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(window_class.c_str(), L"nauterm", origin, size)) {
    CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.QueueConnectionUris(arguments);
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  CloseHandle(instance_mutex);
  return EXIT_SUCCESS;
}
