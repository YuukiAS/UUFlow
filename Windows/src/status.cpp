#include <algorithm>
#include <type_traits>
#include <memory>
#include "status.hpp"
#include <windows.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <cwctype>

namespace uu {
using winrt::Windows::Data::Json::JsonObject;
using winrt::handle;
namespace {
winrt::hstring utf16(const std::string& bytes) {
    if (bytes.empty() || !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes.data(),
                                               int(bytes.size()), nullptr, 0))
        throw std::invalid_argument("UTF-8");
    return winrt::to_hstring(bytes);
}
std::string field(const JsonObject& obj, const wchar_t* key) {
    auto value = obj.GetNamedString(key);
    bool content = false;
    for (wchar_t c : value) {
        if (c < 32 || (c >= 127 && c <= 159)) throw std::invalid_argument("control");
        if (!std::iswspace(c)) content = true;
    }
    if (!content || value.size() > 200) throw std::invalid_argument("field");
    return winrt::to_string(value);
}
}

std::optional<Profile> parseProfile(const std::string& json) try {
    if (json.size() > 8192) return {};
    auto obj = JsonObject::Parse(utf16(json));
    if (!obj.GetNamedBoolean(L"controlling")) return {};
    return Profile{field(obj, L"deviceId"), field(obj, L"window"), field(obj, L"label"),
                   field(obj, L"executable"), obj.HasKey(L"focusClass") ? field(obj, L"focusClass") : ""};
} catch (...) { return {}; }

Connection connection(const std::string& json, const std::string& id) try {
    if (id.empty() || json.size() > 262144) return Connection::unknown;
    auto obj = JsonObject::Parse(utf16(json));
    if ((obj.HasKey(L"success") && !obj.GetNamedBoolean(L"success")) ||
        (obj.HasKey(L"code") && obj.GetNamedNumber(L"code") != 0)) return Connection::unknown;
    auto rows = obj.GetNamedObject(L"data").GetNamedArray(L"connections");
    if (rows.Size() == 0) return Connection::disconnected;
    if (rows.Size() != 1) return Connection::unknown;
    auto row = rows.GetObjectAt(0);
    const auto device = field(row, L"deviceId");
    const auto state = field(row, L"connectionState");
    if (state == "connected") return device == id ? Connection::connected : Connection::disconnected;
    if (state == "offline" || state == "disconnected" || state == "ended") return Connection::disconnected;
    return Connection::unknown;
} catch (...) { return Connection::unknown; }

bool matches(const std::string& json, const std::string& id) {
    return connection(json, id) == Connection::connected;
}

// 只接受托盘从安装目录确定的程序，命令行中没有外部参数。限定读取量和子进程寿命。
Connection query(const std::wstring& cli, const std::string& id) {
    SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
    handle reader, writer;
    if (!CreatePipe(reader.put(), writer.put(), &security, 0) ||
        !SetHandleInformation(reader.get(), HANDLE_FLAG_INHERIT, 0)) return Connection::unknown;
    auto raw = CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE, &security, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (raw == INVALID_HANDLE_VALUE) return Connection::unknown;
    handle nullDevice{raw};
    // 只让查询子进程继承标准流。
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    if (!size) return Connection::unknown;
    auto storage = std::make_unique<unsigned char[]>(size);
    STARTUPINFOEXW startup{};
    startup.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.get());
    if (!InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &size)) return Connection::unknown;
    std::unique_ptr<std::remove_pointer_t<LPPROC_THREAD_ATTRIBUTE_LIST>, decltype(&DeleteProcThreadAttributeList)>
        attributes(startup.lpAttributeList, DeleteProcThreadAttributeList);
    HANDLE allowed[] = {writer.get(), nullDevice.get()};
    if (!UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, allowed,
                                   sizeof(allowed), nullptr, nullptr)) return Connection::unknown;
    auto& info = startup.StartupInfo;
    info.cb = sizeof(startup);
    info.dwFlags = STARTF_USESTDHANDLES;
    info.hStdOutput = writer.get();
    info.hStdError = info.hStdInput = nullDevice.get();
    PROCESS_INFORMATION child{};
    std::wstring command = L"\"" + cli + L"\" device status --json";
    std::string output;
    output.reserve(262144);
    if (!CreateProcessW(cli.c_str(), command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT,
                        nullptr, nullptr, &info, &child)) return Connection::unknown;
    handle process{child.hProcess}, thread{child.hThread};
    writer.close();
    const auto start = GetTickCount64();
    while (GetTickCount64() - start < 800) {
        DWORD available = 0;
        const bool done = WaitForSingleObject(process.get(), 0) == WAIT_OBJECT_0;
        if (!PeekNamedPipe(reader.get(), nullptr, 0, nullptr, &available, nullptr) &&
            GetLastError() != ERROR_BROKEN_PIPE) break;
        if (available) {
            if (output.size() + available > 262144) break;
            DWORD count = 0;
            char buffer[8192];
            if (!ReadFile(reader.get(), buffer, (std::min)(available, DWORD(sizeof(buffer))), &count, nullptr) || !count)
                break;
            output.append(buffer, count);
        } else if (done) {
            DWORD code = 0;
            return GetExitCodeProcess(process.get(), &code) && !code ? connection(output, id) : Connection::unknown;
        } else {
            WaitForSingleObject(process.get(), 8);
        }
    }
    if (WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT && TerminateProcess(process.get(), 1))
        WaitForSingleObject(process.get(), 100);
    return Connection::unknown;
}

uint64_t Status::now() { return GetTickCount64(); }

void Status::cancel() {
    cancelled = true;
}

std::optional<Proof> Status::poll() {
    if (job.valid()) {
        if (job.wait_for(std::chrono::seconds(0)) != std::future_status::ready) return {};
        auto evidence = job.get();
        if (started && (!cancelled || evidence == Connection::disconnected))
            return Proof{*started, evidence == Connection::connected, evidence == Connection::disconnected};
    }
    if (started && now() - *started < 500) return {};
    const auto path = uf_cli();
    if (!path) return Proof{now(), false};
    started = now();
    cancelled = false;
    job = std::async(std::launch::async, [cli = std::wstring(utf16(path)), target = id] {
        winrt::init_apartment();
        auto ok = query(cli, target);
        winrt::uninit_apartment();
        return ok;
    });
    return {};
}
}
