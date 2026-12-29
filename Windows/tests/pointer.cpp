#include "../diagnostics/pointer.hpp"
#include <cstdio>

int main() {
    using namespace pointer;
    const Rect desktop{-1920, -80, 1600, 1080};
    const Rect clipped{-1920, 0, 0, 1080};
    if (visibility(true, 0) != 'H' || visibility(true, 1) != 'V' || visibility(true, 2) != 'S') return 1;
    if (visibility(false, 0) != '?' || visibility(true, 3) != '?') return 2;
    if (restriction(desktop, desktop) != 'N' || restriction(clipped, desktop) != 'Y') return 3;
    if (restriction({}, desktop) != '?' || restriction(clipped, {}) != '?') return 4;
    if (restriction({-1921, 0, 0, 1080}, desktop) != '?') return 5;
    if (sample('A', 'B', true, true, true, false, 'H', 'Y') != State{'A','B','Y','Y','N','H','Y'}) return 6;
    if (sample('-', '-', true, true, true, true, 'H', 'Y') != State{}) return 7;
    if (sample('A', 'A', false, true, true, true, 'V', 'N') != State{'A','A','?','?','?','V','N'}) return 8;
    std::puts("8 pointer checks passed");
}
