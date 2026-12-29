#include "../diagnostics/touchpad.hpp"
#include <cstdio>

using namespace touchpad;
static unsigned checks;
#define CHECK(condition) do { ++checks; if (!(condition)) { std::printf("failed line %d\n", __LINE__); return 1; } } while (0)

static Report frame(unsigned stamp, int dx, int dy, unsigned fingers = 3, bool tip = true) {
    Report p{};
    p.scan = stamp < 100 ? stamp * 200 : stamp;
    p.total = p.used = fingers;
    for (unsigned i = 0; i < fingers; ++i) {
        p.contacts[i] = {i, 4400 + 200 * static_cast<int>(i) + dx, 5000 + dy, tip, true};
    }
    return p;
}

static Gesture armed() {
    Gesture g;
    g.read(frame(1, 0, 0, 1, false), 1, 1, 1, 5);
    return g;
}

int main() {
    struct Example { int x, y; Direction expected; };
    const Example cases[] = {
        {-1600, 0, Direction::left}, {1550, 0, Direction::right},
        {20, -2000, Direction::up}, {100, 1800, Direction::down},
        {200, 0, Direction::none}, {1600, 1600, Direction::none}
    };
    for (auto item : cases) {
        auto g = armed();
        CHECK(g.read(frame(2, 0, 0), 1, 1, 10, 5) == Direction::none);
        auto mid = frame(3, item.x, item.y);
        auto first = mid;
        first.used = 1;
        auto rest = mid;
        rest.total = 0;
        rest.used = 2;
        rest.contacts[0] = mid.contacts[2];
        rest.contacts[1] = mid.contacts[1];
        CHECK(g.read(first, 1, 1, 60, 5) == Direction::none);
        CHECK(g.read(rest, 1, 1, 61, 5) == Direction::none);
        auto end = frame(4, item.x, item.y, 3, false);
        CHECK(g.read(end, 1, 1, 90, 5) == item.expected);
        CHECK(g.read(end, 1, 1, 91, 5) == Direction::none);
    }
    for (int fault = 0; fault < 19; ++fault) {
        auto g = armed();
        g.read(frame(2, 0, 0), 1, 1, 2, 5);
        auto p = frame(3, 1900, 0);
        unsigned device = 1, focus = 1, limit = 5;
        switch (fault) {
        case 0: p = frame(3, 1900, 0, 4); break;
        case 1: p.contacts[1].confidence = false; break;
        case 2: p.contacts[1].id = 0; break;
        case 3: device = 2; break;
        case 4: focus = 2; break;
        case 5: limit = 3; break;
        case 6: p.used = 1; break;
        case 7: p.contacts[2].id = 5; break;
        case 8: p.total = 0; break;
        case 9: p.scan = 1; break;
        case 10: p.contacts[1].x = -1; break;
        case 11: p.contacts[1].x = 3150; break;
        case 12: g.cancel(); break;
        case 13: focus = 0; break;
        case 14: device = 0; break;
        case 15: p.used = 99; break;
        case 16: p.total = 6; break;
        case 17: p.contacts[0].y = 10001; break;
        case 18: p.used = 0; break;
        }
        CHECK(g.read(p, device, focus, 80, limit) == Direction::none);
        CHECK(g.read(frame(4, 1900, 0, 3, false), 1, 1, 100, 5) == Direction::none);
    }
    for (unsigned n : {1u, 2u, 4u, 5u}) {
        auto g = armed();
        CHECK(g.read(frame(2, 0, 0, n), 1, 1, 2, 5) == Direction::none);
        CHECK(g.read(frame(3, 2200, 0, n), 1, 1, 20, 5) == Direction::none);
        CHECK(g.read(frame(4, 2200, 0, n, false), 1, 1, 50, 5) == Direction::none);
    }
    auto g = armed();
    g.read(frame(2, 0, 0), 1, 1, 5, 5);
    g.read(frame(3, 1800, 0), 1, 1, 510, 5);
    CHECK(g.read(frame(4, 1800, 0, 3, false), 1, 1, 540, 5) == Direction::none);
    g.read(frame(5, 0, 0), 1, 1, 545, 5);
    g.read(frame(6, 1800, 0), 1, 1, 600, 5);
    CHECK(g.read(frame(7, 1800, 0, 3, false), 1, 1, 620, 5) == Direction::right);
    g.read(frame(3000, 0, 0), 1, 1, 5000, 5);
    g.read(frame(3400, -1800, 0), 1, 1, 5050, 5);
    CHECK(g.read(frame(3800, -1800, 0, 3, false), 1, 1, 5090, 5) == Direction::left);
    auto four = armed();
    four.read(frame(2, 0, 0, 4), 1, 1, 2, 5);
    auto incomplete = frame(3, 0, 0, 1, false);
    incomplete.contacts[0].id = 3;
    four.read(incomplete, 1, 1, 42, 5);
    four.read(frame(4, 0, 0), 1, 1, 82, 5);
    four.read(frame(5, 1800, 0), 1, 1, 122, 5);
    CHECK(four.read(frame(6, 1800, 0, 3, false), 1, 1, 162, 5) == Direction::none);
    for (int fault : {0, 1, 2}) {
        auto held = armed();
        held.read(frame(2, 0, 0, 4), 1, 1, 10, 5);
        auto damaged = frame(3, 0, 0, 4);
        if (fault == 0) damaged.contacts[3].confidence = false;
        if (fault == 1) damaged.contacts[3].id = 0;
        if (fault == 2) damaged.contacts[0].x = -1;
        held.read(damaged, 1, 1, 30, 5);
        CHECK(!held.accepted);
        auto lastOnly = frame(4, 0, 0, 1, false);
        lastOnly.contacts[0].id = 3;
        held.read(lastOnly, 1, 1, 50, 5);
        held.read(frame(5, 0, 0), 1, 1, 70, 5);
        held.read(frame(6, 1800, 0), 1, 1, 90, 5);
        CHECK(held.read(frame(7, 1800, 0, 3, false), 1, 1, 110, 5) == Direction::none);
        held.read(frame(8, 0, 0, 4, false), 1, 1, 130, 5);
        held.read(frame(9, 0, 0), 1, 1, 150, 5);
        held.read(frame(10, 1800, 0), 1, 1, 170, 5);
        CHECK(held.read(frame(11, 1800, 0, 3, false), 1, 1, 190, 5) == Direction::right);
    }
    for (unsigned slots : {1u, 2u, 3u}) {
        auto interrupted = armed();
        auto partial = frame(2, 0, 0, 4);
        partial.used = slots;
        interrupted.read(partial, 1, 1, 20, 5);
        CHECK(interrupted.pending());
        unsigned invalid = 0;
        interrupted.interrupt(invalid);
        CHECK(!interrupted.pending() && invalid == 1);
        interrupted.interrupt(invalid);
        CHECK(invalid == 1);
    }
    auto reverse = armed();
    reverse.read(frame(2, 0, 0), 1, 1, 2, 5);
    reverse.read(frame(3, 1800, 0), 1, 1, 42, 5);
    auto lifting = frame(4, 1800, 0);
    lifting.contacts[2].tip = false;
    reverse.read(lifting, 1, 1, 50, 5);
    reverse.read(frame(5, -1800, 0, 2), 1, 1, 90, 5);
    CHECK(reverse.read(frame(6, -1800, 0, 2, false), 1, 1, 120, 5) == Direction::none);
    auto gap = armed();
    gap.read(frame(2, 0, 0), 1, 1, 2, 5);
    gap.read(frame(10002, 1800, 0), 1, 1, 42, 5);
    CHECK(gap.read(frame(10102, 1800, 0, 3, false), 1, 1, 82, 5) == Direction::none);
    Gesture batch;
    batch.read(frame(65000, 0, 0, 1, false), 1, 1, 10, 5);
    batch.read(frame(65100, 0, 0), 1, 1, 10, 5);
    batch.read(frame(65500, 0, 1800), 1, 1, 10, 5);
    CHECK(batch.read(frame(100, 0, 1800, 3, false), 1, 1, 10, 5) == Direction::down);
    for (unsigned delay : {100u, 231u, 2000u}) {
        Gesture repeated;
        repeated.read(frame(600, 0, 0, 1, false), 1, 1, 1, 5);
        for (unsigned copy = 0; copy < 3; ++copy) {
            unsigned t = 10 + delay * copy + (copy == 2 ? 140 : 0);
            repeated.read(frame(1000, 0, 0), 1, 1, t, 5);
            repeated.read(frame(1400, 1800, 0), 1, 1, t + 40, 5);
            CHECK(repeated.read(frame(1800, 1800, 0, 3, false), 1, 1, t + 80, 5)
                  == (copy == 0 ? Direction::right : Direction::none));
        }
    }
    for (unsigned repeat = 0; repeat < 2; ++repeat) {
        auto missing = armed();
        missing.read(frame(2, 0, 0, 4), 1, 1, 2, 5);
        missing.read(incomplete, 1, 1, 42, 5);
        auto duplicate = incomplete;
        if (repeat) duplicate.scan = frame(4, 0, 0).scan;
        missing.read(duplicate, 1, 1, 53, 5);
        missing.read(frame(5, 0, 0), 1, 1, 82, 5);
        missing.read(frame(6, 1800, 0), 1, 1, 122, 5);
        CHECK(missing.read(frame(7, 1800, 0, 3, false), 1, 1, 162, 5) == Direction::none);
    }
    for (int mode : {0, 1, 2, 3, 4}) {
        auto held = armed();
        auto firstFour = frame(2, 0, 0, 4);
        if (mode == 1) firstFour.contacts[3].confidence = false;
        if (mode == 2) firstFour.used = 3;
        if (mode == 3) firstFour.contacts[3].id = 0;
        if (mode == 4) firstFour.contacts[0].x = -1;
        held.read(firstFour, 1, 1, 2, 5);
        unsigned invalid = 0;
        if (mode == 2) held.interrupt(invalid);
        for (unsigned t : {42u, 120u, 200u}) held.read(incomplete, 1, 1, t, 5);
        held.read(frame(5, 0, 0), 1, 1, 220, 5);
        held.read(frame(6, 1800, 0), 1, 1, 240, 5);
        CHECK(held.read(frame(7, 1800, 0, 3, false), 1, 1, 260, 5) == Direction::none);
        held.read(frame(8, 0, 0, 4, false), 1, 1, 280, 5);
        held.read(frame(9, 0, 0), 1, 1, 300, 5);
        held.read(frame(10, 1800, 0), 1, 1, 320, 5);
        CHECK(held.read(frame(11, 1800, 0, 3, false), 1, 1, 340, 5) == Direction::right);
    }
    for (unsigned gap : {151u, 220u, 2000u}) {
        auto waiting = armed();
        waiting.read(frame(2, 0, 0, 4), 1, 1, 2, 5);
        waiting.read(incomplete, 1, 1, 2 + gap, 5);
        waiting.read(frame(4, 0, 0), 1, 1, 20 + gap, 5);
        waiting.read(frame(5, 1800, 0), 1, 1, 40 + gap, 5);
        CHECK(waiting.read(frame(6, 1800, 0, 3, false), 1, 1, 60 + gap, 5) == Direction::none);
        waiting.read(frame(7, 0, 0), 1, 1, 80 + gap, 5);
        waiting.read(frame(8, 1800, 0), 1, 1, 100 + gap, 5);
        CHECK(waiting.read(frame(9, 1800, 0, 3, false), 1, 1, 120 + gap, 5) == Direction::right);
    }
    for (unsigned firstScan : {3000u, 200u, 400u}) {
        auto early = armed();
        unsigned invalid = 0;
        const auto damaged = frame(firstScan, 0, 0, 4);
        if (firstScan == 400) early.interrupt(invalid, damaged.total); // 已读出触点数，随后坐标解码失败
        else early.read(damaged, 1, 1, 2, 5);
        auto tail = incomplete;
        tail.scan = firstScan + 200;
        early.read(tail, 1, 1, 10, 5);
        early.read(frame(firstScan + 400, 0, 0), 1, 1, 30, 5);
        early.read(frame(firstScan + 600, 1800, 0), 1, 1, 50, 5);
        CHECK(early.read(frame(firstScan + 800, 1800, 0, 3, false), 1, 1, 70, 5) == Direction::none);
        early.read(frame(firstScan + 1000, 0, 0, 4, false), 1, 1, 90, 5);
        early.read(frame(firstScan + 1200, 0, 0), 1, 1, 110, 5);
        early.read(frame(firstScan + 1400, 1800, 0), 1, 1, 130, 5);
        CHECK(early.read(frame(firstScan + 1600, 1800, 0, 3, false), 1, 1, 150, 5) == Direction::right);
    }
    for (unsigned jump : {1u, 400u}) {
        Gesture last;
        last.read(frame(600, 0, 0, 1, false), 1, 1, 1, 5);
        last.read(frame(1000, 0, 0), 1, 1, 2, 5);
        last.read(frame(1000 + jump, 1800, 0), 1, 1, 42, 5);
        CHECK(last.read(frame(1000 + 2 * jump, jump == 1 ? 1800 : -1800, 0, 3, false), 1, 1, 82, 5)
              == Direction::none);
    }
    Gesture conflict;
    conflict.read(frame(600, 0, 0, 1, false), 1, 1, 1, 5);
    conflict.read(frame(1000, 0, 0), 1, 1, 5, 5);
    conflict.read(frame(1400, 1800, 0), 1, 1, 45, 5);
    conflict.read(frame(1400, 1800, 0, 4), 1, 1, 46, 5);
    CHECK(conflict.read(frame(1800, 1800, 0, 3, false), 1, 1, 85, 5) == Direction::none);
    std::printf("%u touchpad checks passed\n", checks);
}
