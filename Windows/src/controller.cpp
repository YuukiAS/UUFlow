#include "controller.hpp"
#include <algorithm>
#include <utility>
#include <cstdio>

namespace uu {
Controller::Controller(Probe& status, std::string code, std::string name)
    : probe(status), pair(std::move(code)), label(std::move(name)),
      isolated(label.empty() || !encode(pair, 0, Action::region)), deadline(probe.now() + 300000) {}

void Controller::drop(int code) {
    if (stopped) return;
    if (router.ready()) router.reset();
    measured.reset();
    if (code == 5) focusedSince.reset();
    if (code != 5 || reason != 5) probe.cancel();
    reason = code;
    stopped = code == 3 || code == 4 || code == 9 || code == 10;
    sent = false;
}

void Controller::guardFocus() {
    if (probe.now() >= deadline) drop(4);
    else if (!uf_focused()) drop(5);
    else if (router.ready() && (!measured || !fresh(*measured, probe.now()))) drop(6);
}

void Controller::refresh() {
    if (isolated || stopped) return;
    guardFocus();
    if (stopped) return;
    const bool front = uf_focused();
    if (!front && !confirmed) return;
    if (front && !focusedSince) focusedSince = probe.now();
    const auto proof = probe.poll();
    if (!proof) return;
    const auto tick = probe.now();
    // 失焦期间只采纳断连证据，绝不借此恢复目标。
    const bool timely = tick >= proof->measured && tick - proof->measured <= 900;
    if (confirmed && proof->disconnected) return drop(10);
    if (!front) return;
    if (!proof->valid || !timely || !focusedSince || proof->measured < *focusedSince || !uf_focused())
        return drop(6);
    if (!router.ready()) {
        if (uf_injected()) return;
        Router::Keys held;
        for (int vk = 8; vk < 255; ++vk)
            if ((vk < 16 || vk > 18) && uf_down(vk)) held.set(vk);
        router.confirm(held);
    }
    measured = proof->measured;
    confirmed = true;
    reason = 0;
}

int Controller::event(int key, int flags) {
    if (isolated) return 0;
    const auto now = probe.now();
    if (!stopped && router.ready()) guardFocus();
    const bool before = router.remote();
    const auto age = uint64_t(unsigned(flags) >> 3);
    const auto edge = now - std::min(age, now);
    bool blocked = (flags & 4) != 0 || age >= 500 || age > now || probe.now() - edge >= 500;
    if (key == 162 || key == 163) blocked |= uf_down(key == 162 ? 163 : 162) != 0;
    for (int vk : {1, 2, 4, 5, 6}) blocked |= uf_down(vk) != 0;
    auto result = router.key(key, flags & 1, edge, flags & 2, blocked);
    // 钩子看见的重复按下优先于异步查询的一次空读。
    if (stopped && result.consume && (flags & 1)) drainStart = now;
    if (before != router.remote()) sent = false;
    if (!result.action) return result.consume;

    guardFocus();
    if (!router.claim(result)) { drop(3); return 1; }
    const auto frame = encode(pair, count++, *result.action);
    if (!frame || !measured || !uf_send_until(frame->data(), int32_t(frame->size()),
                                               std::min({deadline, *measured + 1500, now + 400}))) {
        drop(3);
        return 1;
    }
    // 窗口消息入队只表示尝试过一次，不代表目标已执行。
    posted = count;
    sent = true;
    if (count == 4) drop(9);
    return 1;
}

void Controller::present() {
    while (logged < posted) {
        std::printf("controller slot=%d suppressed=1 requested=1 confirmed=unknown\n", ++logged);
        std::fflush(stdout);
    }
    displayed = router.view();
    const auto name = !router.ready() ? "" : sample ? "书桌 Mac" : label.c_str();
    int message = sample ? 1 : isolated ? 2 : sent ? 7 : reason;
    uf_display(router.ready(), displayed.remote, sample, name, message);
}

bool Controller::canStop() {
    if (!stopped) return false;
    if (!router.draining()) return true;
    if (!drainStart) drainStart = probe.now();
    if (probe.now() - *drainStart < 5000) return false;
    for (int vk : {9, 20, 37, 39, 83}) if (router.awaitingRelease(vk) && uf_down(vk)) return false;
    return true;
}

int Controller::process(int kind, int key, int flags) {
    switch (kind) {
    case UF_REFRESH: refresh(); break;
    case UF_KEY: return event(key, flags);
    case UF_DISCONNECTED: if (!isolated) drop(10); break;
    case UF_BLUR: if (!isolated) drop(5); break;
    case UF_PRESS: pressed = displayed; return 0;
    case UF_RELEASE: pressed.reset(); return 0;
    case UF_CHOICE:
        refresh();
        if (router.choose(pressed.value_or(displayed))) sent = false;
        break;
    case UF_SAMPLE:
        if (!isolated) return 0;
        sample = !sample;
        if (sample) router.confirm(); else router.reset();
        break;
    case UF_MOUSE: router.cancelTap(); return 0;
    default: drop(3); break;
    }
    present();
    return canStop();
}
}
