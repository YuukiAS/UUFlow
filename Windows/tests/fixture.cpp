#include <iostream>
#include <windows.h>
#include <string_view>

int main(int argc, char** argv) {
    if (argc != 4 || std::string_view(argv[1]) != "device" || std::string_view(argv[2]) != "status" ||
        std::string_view(argv[3]) != "--json") return 2;
    wchar_t value[32];
    if (!GetEnvironmentVariableW(L"UF_FIXTURE", value, 32)) return 3;
    std::wstring_view mode(value);
    if (mode == L"timeout") Sleep(3000);
    if (mode == L"overflow") std::cout << std::string(262145, ' ');
    std::cout << R"({"success":true,"code":0,"data":{"connections":[{"deviceId":"A","connectionState":"connected"}]}})";
    return mode == L"error" ? 1 : 0;
}
