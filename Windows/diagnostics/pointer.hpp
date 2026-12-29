#pragma once

namespace pointer {
struct Rect {
    long left, top, right, bottom;
    bool operator==(const Rect&) const = default;
};

constexpr char visibility(bool valid, unsigned long flags) {
    if (!valid) return '?';
    switch (flags) {
    case 0: return 'H';
    case 1: return 'V';
    case 2: return 'S';
    default: return '?';
    }
}

constexpr char restriction(Rect clip, Rect desktop) {
    if (clip.left >= clip.right || clip.top >= clip.bottom ||
        clip.left < desktop.left || clip.right > desktop.right ||
        clip.top < desktop.top || clip.bottom > desktop.bottom) return '?';
    return clip == desktop ? 'N' : 'Y';
}

struct State {
    char foreground = '-', hover = '-', active = '?', focus = '?', capture = '?', cursor = '?', clipped = '?';
    bool operator==(const State&) const = default;
};

constexpr bool identified(char id) { return id >= 'A' && id <= 'Z'; }
constexpr State sample(char fg, char hover, bool valid, bool active, bool focus, bool capture,
                       char cursor, char clipped) {
    if (!identified(fg) && !identified(hover)) return {};
    auto status = [=](bool flag) { return valid && identified(fg) ? (flag ? 'Y' : 'N') : '?'; };
    return {fg, hover, status(active), status(focus), status(capture), cursor, clipped};
}
}
