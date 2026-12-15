// One lifetime per service. Keep the child handle, stdin and resource leases
// even when the launcher disconnects. No process is ever stopped by name/PID.
#include <windows.h>

#include <cstdio>
#include <string>
#include <thread>

namespace {
using std::wstring;

int Fail(const char* stage) {
  const DWORD error = GetLastError();
  fprintf(stderr, "Service host: %s (Windows error %lu)\n", stage, error);
  return 1;
}

wstring Quote(const wstring& value) {
  wstring result = L"\"";
  size_t slashes = 0;
  for (const auto c : value) {
    if (c == L'\\') {
      ++slashes;
    } else {
      result.append(c == L'"' ? 2 * slashes + 1 : slashes, L'\\');
      result += c;
      slashes = 0;
    }
  }
  return result.append(2 * slashes, L'\\') + L"\"";
}

void Relay(HANDLE source, HANDLE destination) {
  char buffer[16384];
  DWORD count = 0;
  while (ReadFile(source, buffer, sizeof(buffer), &count, nullptr) && count) {
    DWORD sent = 0;
    // Drain both streams after the launcher exits, too.
    if (destination && !WriteFile(destination, buffer, count, &sent, nullptr)) {
      destination = nullptr;
    }
  }
}

BOOL WINAPI IgnoreBreak(DWORD event) { return event == CTRL_BREAK_EVENT; }

void RequestStop(const wstring& kind, const PROCESS_INFORMATION& child,
                 HANDLE input) {
  if (WaitForSingleObject(child.hProcess, 0) != WAIT_TIMEOUT) return;
  if (kind == L"world") {
    // AzerothCore's shutdown command requires a strictly positive delay.
    constexpr char command[] = "server shutdown 1\r\n";
    DWORD written = 0;
    if (!WriteFile(input, command, sizeof(command) - 1, &written, nullptr) ||
        written != sizeof(command) - 1) {
      fprintf(stderr, "Service host: could not send World shutdown command\n");
    }
  } else if (kind == L"mysql") {
    const auto name = L"MYSQLShutdown" + std::to_wstring(child.dwProcessId);
    HANDLE event = OpenEventW(EVENT_MODIFY_STATE, FALSE, name.c_str());
    if (event) {
      if (WaitForSingleObject(child.hProcess, 0) == WAIT_TIMEOUT) SetEvent(event);
      CloseHandle(event);
    }
  } else if (kind == L"auth") {
    // Never broadcast to a shared console. The child got its own hidden
    // console at creation. Only this host and the exact child may be present.
    FreeConsole();
    if (!AttachConsole(child.dwProcessId)) return;
    DWORD ids[3] = {};
    if (SetConsoleCtrlHandler(IgnoreBreak, TRUE) &&
        GetConsoleProcessList(ids, 3) == 2 &&
        (ids[0] == child.dwProcessId || ids[1] == child.dwProcessId) &&
        WaitForSingleObject(child.hProcess, 0) == WAIT_TIMEOUT) {
      GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, 0);
    }
    // Remain attached until exit. Detaching here can race the control handler.
  }
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  // key, port lease, optional data/log lease, kind, absolute exe, arguments...
  if (argc < 6) return 1;
  const wstring key = L"Local\\Arcane." + wstring(argv[1]);
  for (int i : {2, 3}) {
    if (!*argv[i]) continue;
    const auto lease = L"Global\\Arcane." + wstring(argv[i]);
    // The OS releases these leases on host exit.
    HANDLE lock = CreateEventW(nullptr, TRUE, FALSE, lease.c_str());
    if (!lock || GetLastError() == ERROR_ALREADY_EXISTS) {
      return Fail("port, data or log already in use");
    }
  }

  // Three aligned 64-bit values, read by WindowsServices. Publish PID last.
  constexpr DWORD size = 3 * sizeof(LONG64);
  HANDLE map = CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE,
                                  0, size, key.c_str());
  if (!map || GetLastError() == ERROR_ALREADY_EXISTS) return Fail("instance busy");
  auto info = static_cast<LONG64*>(MapViewOfFile(map, FILE_MAP_WRITE, 0, 0, size));
  if (!info) return Fail("mapping");

  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_HIDE;
  HANDLE input, output, errors;
  if (!CreatePipe(&startup.hStdInput, &input, &security, 0) ||
      !CreatePipe(&output, &startup.hStdOutput, &security, 0) ||
      !CreatePipe(&errors, &startup.hStdError, &security, 0)) {
    return Fail("pipes");
  }
  for (HANDLE h : {input, output, errors, GetStdHandle(STD_OUTPUT_HANDLE),
                   GetStdHandle(STD_ERROR_HANDLE), GetStdHandle(STD_INPUT_HANDLE)}) {
    SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
  }
  wstring command = Quote(argv[5]);
  for (int i = 6; i < argc; ++i) command += L" " + Quote(argv[i]);
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(argv[5], command.data(), nullptr, nullptr, TRUE,
                      CREATE_NEW_CONSOLE, nullptr, nullptr, &startup, &child)) {
    return Fail("CreateProcess");
  }
  CloseHandle(child.hThread);
  CloseHandle(startup.hStdInput);
  CloseHandle(startup.hStdOutput);
  CloseHandle(startup.hStdError);
  std::thread(Relay, output, GetStdHandle(STD_OUTPUT_HANDLE)).detach();
  std::thread(Relay, errors, GetStdHandle(STD_ERROR_HANDLE)).detach();

  FILETIME created{}, exited{}, kernel{}, user{};
  GetProcessTimes(child.hProcess, &created, &exited, &kernel, &user);
  info[0] = (static_cast<LONG64>(created.dwHighDateTime) << 32) |
            created.dwLowDateTime;
  info[1] = GetCurrentProcessId();
  const auto run = key + L"." + std::to_wstring(child.dwProcessId) + L"." +
                   std::to_wstring(info[0]);
  HANDLE stop = CreateEventW(nullptr, FALSE, FALSE, (run + L".stop").c_str());
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, (run + L".ready").c_str());
  if (stop && ready && info[0]) InterlockedExchange64(&info[2], child.dwProcessId);

  HANDLE handles[] = {child.hProcess, stop};
  while (WaitForMultipleObjects(2, handles, FALSE, INFINITE) == WAIT_OBJECT_0 + 1) {
    RequestStop(argv[4], child, input);
  }
  WaitForSingleObject(child.hProcess, INFINITE);
  DWORD code = 1;
  GetExitCodeProcess(child.hProcess, &code);
  return static_cast<int>(code);
}
