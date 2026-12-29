#include "status.hpp"
#include <iostream>
#include <source_location>
#include <stdexcept>
#include <winrt/base.h>
#include <windows.h>

using namespace uu;
const char* uf_cli() { return nullptr; }
static void check(bool ok, std::source_location loc = std::source_location::current()) {
    if (!ok) { std::cerr << "status test line " << loc.line() << "\n"; throw std::runtime_error("status contract"); }
}

int wmain(int argc, wchar_t** argv) try {
    winrt::init_apartment();
    const std::string item = R"({"deviceId":"A","connectionState":"connected"})";
    auto body = [&](const std::string& data) { return R"("data":{"connections":[)" + data + "]}}"; };
    auto ok = "{" + body(item);
    check(matches(ok, "A") && !matches(ok, "B") && !matches(ok, ""));
    for (auto s : {"{" + body(""), "{" + body(item + "," + item),
                   "{\"code\":1," + body(item), "{\"success\":false," + body(item),
                   "{\"success\":1," + body(item), std::string(262145, ' ') + ok,
                   std::string("{"), "{" + body(R"({"deviceId":"A","connectionState":"offline"})")})
        check(!matches(s, "A"));
    check(connection("{" + body(""), "A") == Connection::disconnected);
    check(connection(ok, "B") == Connection::disconnected);
    check(connection("{" + body(R"({"deviceId":"A","connectionState":"offline"})"), "A") == Connection::disconnected);
    check(connection("{" + body(item + "," + item), "A") == Connection::unknown);
    check(connection("{\"success\":false," + body(""), "A") == Connection::unknown);
    auto profile = R"({"deviceId":"A","window":"W","label":"L","controlling":true,"executable":"bin.exe"})";
    check(parseProfile(profile).has_value());
    for (std::string field : {"false", "1", "\"true\"", "null"})
        check(!parseProfile(R"({"deviceId":"A","window":"W","label":"L","controlling":)" + field + R"(,"executable":"bin.exe"})"));
    check(!parseProfile(std::string(8193, ' ') + profile));
    check(!parseProfile(R"({"deviceId":"A","window":"W\u0000x","label":"L","controlling":true,"executable":"bin.exe"})"));
    check(argc == 2);
    for (auto mode : {L"ok", L"error", L"timeout", L"overflow", L"ok"}) {
        check(SetEnvironmentVariableW(L"UF_FIXTURE", mode) != 0);
        check(query(argv[1], "A") == (std::wstring_view(mode) == L"ok" ? Connection::connected : Connection::unknown));
    }
    std::cout << "profile, target identity, invalid JSON, CLI timeout, output limit, recovery passed\n";
} catch (...) { return 1; }
