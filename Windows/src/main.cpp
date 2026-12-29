#include "controller.hpp"
#include <windows.h>
#include <shellapi.h>
#ifndef UUFLOW_TRIAL_ONLY
#include "status.hpp"
#include <winrt/base.h>
#include <filesystem>
#include <fstream>
#endif

namespace {
uu::Controller* application = nullptr;
int32_t dispatch(int32_t kind, int32_t vk, int32_t flags) noexcept {
    try { return application->process(kind, vk, flags); }
    catch (...) {
        application->process(UF_ERROR);
        return 0;
    }
}

#ifdef UUFLOW_TRIAL_ONLY
// 独立试用不链接真实会话查询，也不读取试验配置。唯一可选目标是面板内的示例。
struct TrialProbe final : uu::Probe {
    uint64_t now() override { return GetTickCount64(); }
    void cancel() override {}
    std::optional<uu::Proof> poll() override { return {}; }
};
#else
std::wstring environment(const wchar_t* key) {
    std::wstring result(32768, L'\0');
    auto size = GetEnvironmentVariableW(key, result.data(), DWORD(result.size()));
    if (!size || size >= result.size()) return {};
    result.resize(size);
    return result;
}

std::optional<uu::Profile> load() {
    std::filesystem::path path{environment(L"UUFLOW_CONTROLLER_PROFILE")};
    if (!path.is_absolute() || !std::filesystem::is_regular_file(path)) return {};
    std::ifstream input(path, std::ios::binary);
    std::string bytes(8193, '\0');
    input.read(bytes.data(), std::streamsize(bytes.size()));
    if (!input.eof() || input.bad()) return {};
    bytes.resize(size_t(input.gcount()));
    return uu::parseProfile(bytes);
}
#endif
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) try {
    int argc = 0;
    auto argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return 2;
    bool test = argc == 2 && std::wstring_view(argv[1]) == L"--self-test";
    bool live = argc == 2 && std::wstring_view(argv[1]) == L"--pilot";
    LocalFree(argv);
    if (argc != 1 && !test && !live) return 2;

#ifdef UUFLOW_TRIAL_ONLY
    if (live) return 11;
    TrialProbe probe;
    uu::Controller controller(probe);
    application = &controller;
    return uf_run(dispatch, "", "", "", test);
#else
    uu::Profile profile;
    std::string pair;
    if (live) {
        winrt::init_apartment(winrt::apartment_type::single_threaded);
        auto candidate = load();
        pair = winrt::to_string(environment(L"UUFLOW_PILOT"));
        if (!candidate || !uu::encode(pair, 0, uu::Action::region)) return 11;
        if (!SetEnvironmentVariableW(L"UUFLOW_CONTROLLER_PROFILE", nullptr) ||
            !SetEnvironmentVariableW(L"UUFLOW_PILOT", nullptr)) return 11;
        profile = *candidate;
    }
    uu::Status probe(profile.id);
    uu::Controller controller(probe, pair, profile.label);
    application = &controller;
    return uf_run(dispatch, profile.window.c_str(), profile.executable.c_str(), profile.focusClass.c_str(), test);
#endif
} catch (...) { return 11; }
