#pragma once
#include "controller.hpp"
#include <future>

namespace uu {
struct Profile {
    std::string id, window, label, executable, focusClass;
};
std::optional<Profile> parseProfile(const std::string& json);
bool matches(const std::string& json, const std::string& id);
bool query(const std::wstring& cli, const std::string& id);

class Status final : public Probe {
public:
    explicit Status(const std::string& device) : id(device) {}
    uint64_t now() override;
    void cancel() override;
    std::optional<Proof> poll() override;
private:
    std::string id;
    std::future<bool> job;
    bool cancelled = false;
    std::optional<uint64_t> started;
};
}
