#include "routing.hpp"

namespace uu {
namespace {
constexpr int ctrl = 162, alt = 164, shift = 160, win = 91;
constexpr int caps = 20, tab = 9, left = 37, right = 39, sKey = 83;
constexpr Router::Decision consumed{true, {}, {}, 0};
}

std::optional<Frame> encode(std::string_view pair, int slot, Action action) {
    if (slot < 0 || slot >= 4 || int(action) < 0 || int(action) >= 5 || pair.size() != 4) return {};
    // 与 Mac 的 PilotPair 一致。配对序号只用于分轮，不提供身份验证。
    int rank = 0, used = 0, remaining = 4;
    for (char c : pair) {
        if (c < '1' || c > '4') return {};
        const int bit = 1 << (c - '1');
        if (used & bit) return {};
        int index = 0;
        for (int smaller = 1; smaller < bit; smaller <<= 1)
            if (!(used & smaller)) ++index;
        rank = rank * remaining-- + index;
        used |= bit;
    }
    int payload = (slot * 5 + int(action)) * 24 + rank;
    Frame out{13};
    int previous = 14, cursor = 1, check = 13;
    auto append = [&](int digit) {
        previous = 14 + digit + (14 + digit >= previous);
        out[cursor++] = previous;
    };
    for (int i = 0; i < 5; ++i) {
        append(payload % 6);
        payload /= 6;
        check = (check * 7 + previous) % 31;
    }
    append(check % 6);
    append(check / 6);
    return out;
}

void Router::reset() {
    ++generation;
    valid = toRemote = false;
    pending.reset();
    tap = 0;
    held.reset();
    discarded |= captured;
    captured.reset();
}

void Router::confirm(Keys current) {
    reset();
    held = current;
    valid = true;
}

void Router::confirm(std::initializer_list<int> current) {
    Keys keys;
    for (int vk : current) keys.set(vk);
    confirm(keys);
}

bool Router::choose(View snapshot) {
    if (!valid || snapshot != view()) return false;
    tap = 0;
    pending.reset();
    ++generation;
    toRemote = !toRemote;
    return true;
}

std::optional<Action> Router::chord(int vk) const {
    auto has = [&](int first) { return held[first] || held[first + 1]; };
    if (held.count() == 1 && vk == tab && has(alt)) return Action::switchApplication;
    if (held.count() != 2 || !has(win)) return {};
    if (vk == sKey && has(shift)) return Action::region;
    if (has(ctrl) && vk == left) return Action::previousSpace;
    if (has(ctrl) && vk == right) return Action::nextSpace;
    return {};
}

Router::Decision Router::send(Action action) {
    pending = Decision{true, action, view(), ++sequence};
    return *pending;
}

bool Router::claim(const Decision& request) {
    if (!valid || !toRemote || !pending || *pending != request) return false;
    pending.reset();
    return true;
}

Router::Decision Router::key(int vk, bool down, uint64_t now, bool repeat, bool mouse) {
    if (vk <= 0 || vk >= 256) { cancelTap(); return {}; }
    // 丢失焦点只清理触发资格，已吞掉的按键仍需吃掉同一次按压的尾部。
    if (discarded[vk]) {
        if (!down) {
            discarded.reset(vk);
            held.reset(vk);
            return consumed;
        }
        if (repeat || held[vk]) return consumed;
        discarded.reset(vk);
    }
    if (!valid) return {};
    if (down) {
        cancelTap();
        const bool alone = held.none() && discarded.none() && !mouse;
        const auto intent = toRemote && discarded.none() && !mouse ? chord(vk) : std::nullopt;
        const bool existing = held[vk];
        held.set(vk);
        if (existing || repeat) return captured[vk] ? consumed : Decision{};
        if (alone && (vk == ctrl || vk == ctrl + 1 || (toRemote && vk == caps))) {
            tap = vk;
            started = now;
        }
        if (toRemote && vk == caps) { captured.set(vk); return consumed; }
        if (intent) { captured.set(vk); return send(*intent); }
        return {};
    }
    const bool suppress = captured[vk];
    const bool clean = !mouse && !repeat && tap == vk && held[vk] && held.count() == 1;
    held.reset(vk);
    captured.reset(vk);
    cancelTap();
    if (clean && now >= started && now - started < 500) {
        if (vk == caps) return send(Action::switchInputSource);
        toggle();
    }
    return suppress ? consumed : Decision{};
}
}
