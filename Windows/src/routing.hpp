#pragma once
#include <array>
#include <bitset>
#include <cstdint>
#include <initializer_list>
#include <optional>
#include <string_view>

namespace uu {
enum class Action {
#define UF_ACTION(name, value) name = value,
#include "actions.def"
#undef UF_ACTION
};

using Frame = std::array<int32_t, 8>;
std::optional<Frame> encode(std::string_view pair, int slot, Action action);

constexpr bool fresh(uint64_t measured, uint64_t now) {
    return now >= measured && now - measured < 1500;
}

class Router {
public:
    struct View {
        const Router* owner = nullptr;
        uint64_t generation = 0;
        bool remote = false;
        bool operator==(const View&) const = default;
    };
    struct Decision {
        bool consume = false;
        std::optional<Action> action;
        View from;
        uint64_t sequence = 0;
        bool operator==(const Decision&) const = default;
    };
    Router() = default;
    Router(const Router&) = delete;
    Router& operator=(const Router&) = delete;
    using Keys = std::bitset<256>;
    void confirm(Keys held = {});
    void confirm(std::initializer_list<int> held);
    void reset();
    bool ready() const { return valid; }
    bool remote() const { return toRemote; }
    bool draining() const { return captured.any() || discarded.any(); }
    bool awaitingRelease(int vk) const { return captured[vk] || discarded[vk]; }
    View view() const { return {this, generation, toRemote}; }
    bool choose(View snapshot);
    void toggle() { choose(view()); }
    void cancelTap() { tap = 0; }
    Decision key(int vk, bool down, uint64_t now, bool repeat = false, bool mouse = false);
    bool claim(const Decision& request);
private:
    std::optional<Action> chord(int vk) const;
    Decision send(Action action);
    Keys held, captured, discarded;
    uint64_t generation = 0, sequence = 0, started = 0;
    int tap = 0;
    bool valid = false, toRemote = false;
    std::optional<Decision> pending;
};
}
