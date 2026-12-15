// Disposable loopback services for the Windows integration test. Never shipped.
#include <winsock2.h>
#include <windows.h>

#include <cstdio>
#include <fstream>
#include <iostream>
#include <string>

HANDLE stopped;
BOOL WINAPI OnBreak(DWORD type) {
  return type == CTRL_BREAK_EVENT && SetEvent(stopped);
}

int wmain(int argc, wchar_t** argv) {
  int port = 0;
  std::string kind;
  std::ifstream("fixture.txt") >> kind >> port;
  for (int i = 1; i < argc; i++) {
    std::wstring arg(argv[i]);
    if (arg.find(L"--port=") == 0) port = std::stoi(arg.substr(7));
  }
  if (!port) return 1;
  WSADATA data;
  WSAStartup(MAKEWORD(2, 2), &data);
  SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in address{};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  address.sin_port = htons(static_cast<unsigned short>(port));
  if (bind(listener, reinterpret_cast<sockaddr*>(&address), sizeof(address)) ||
      listen(listener, 5)) return 2;
  const auto name = L"MYSQLShutdown" + std::to_wstring(GetCurrentProcessId());
  stopped = CreateEventW(nullptr, TRUE, FALSE, name.c_str());
  SetConsoleCtrlHandler(OnBreak, TRUE);
  // No hung fixture survives an aborted test.
  CreateThread(nullptr, 0, [](LPVOID) -> DWORD {
    Sleep(45000);
    ExitProcess(3);
  }, nullptr, 0, nullptr);
  std::cerr << "fixture stderr" << std::endl;
  if (kind == "world") {
    std::cout << "(worldserver-daemon) ready..." << std::endl;
    std::string command;
    // AzerothCore rejects a nonpositive delay and keeps the world running.
    while (std::getline(std::cin, command)) {
      if (command == "server shutdown 0") {
        std::cerr << "Invalid shutdown delay" << std::endl;
        continue;
      }
      if (command != "server shutdown 1") return 4;
      Sleep(1000);
      return 0;
    }
    return 4;
  }
  if (kind == "auth") {
    std::cout << "Added realm" << std::endl;
    return WaitForSingleObject(stopped, 40000) == WAIT_OBJECT_0 ? 0 : 5;
  }
  std::cout << "ready for connections" << std::endl;
  while (WaitForSingleObject(stopped, 0) == WAIT_TIMEOUT) {
    fd_set sockets;
    FD_ZERO(&sockets);
    FD_SET(listener, &sockets);
    timeval interval{0, 50000};
    if (select(0, &sockets, nullptr, nullptr, &interval) > 0) {
      SOCKET connection = accept(listener, nullptr, nullptr);
      send(connection, "\x06\0\0\0\x0a""test\0", 10, 0);
      closesocket(connection);
    }
  }
  return 0;
}
