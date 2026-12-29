#include "controller.hpp"
#include <algorithm>
#include <iostream>
#include <stdexcept>

using namespace uu;
static bool focused = true, accept = true, ready, remote, sample;
static uint64_t tick = 100;
static int sends, reason;
static Frame frame;
static void check(bool ok, const char* why) { if (!ok) throw std::runtime_error(why); }
int32_t uf_focused() { return focused; }
static bool injected = false;
int32_t uf_injected() { return injected; }
static int localHold;
int32_t uf_down(int32_t vk) { return (injected && vk == 160) || vk == localHold; }
int32_t uf_send_until(const int32_t* data, int32_t size, uint64_t deadline) {
    check(deadline > tick && deadline <= tick + 400, "request deadline");
    check(focused && size == 8, "bad post");
    std::copy_n(data, size, frame.begin());
    ++sends;
    return accept;
}
void uf_display(int32_t valid, int32_t dest, int32_t demo, const char* name, int32_t code) {
    ready = valid; remote = dest; sample = demo; reason = code;
    check(bool(*name) == ready, "label on confirmed target only");
    if (sample) check(std::string_view(name) == "书桌 Mac", "sample target");
}
class Fake : public Probe {
public:
    std::optional<Proof> next;
    uint64_t now() override { return tick; }
    void cancel() override { if (next && !next->disconnected) next.reset(); }
    std::optional<Proof> poll() override { auto proof = next; next.reset(); return proof; }
};

int main(int argc, char** argv) try {
    Fake probe;
    if (argc == 2 && std::string_view(argv[1]) == "--workspace-frames") {
        Controller sender(probe, "1234", "sample");
        probe.next = Proof{tick, true};
        sender.process(UF_REFRESH);
        sender.process(UF_CHOICE);
        for (int slot = 0; slot < 2; ++slot) {
            sender.process(UF_KEY, 164, 1);
            check(sender.process(UF_KEY, 9, 1) && sender.process(UF_KEY, 9, 0), "tab not claimed");
            sender.process(UF_KEY, 164, 0);
            check(sends == slot + 1 && frame == encode("1234", slot, Action::switchApplication), "wrong window frame");
            for (auto code : frame) std::cout << code << ' ';
            std::cout << '\n';
        }
        return std::cout ? 0 : 1;
    }
    if (argc == 2 && std::string_view(argv[1]) == "--host-frame") {
        Controller sender(probe, "1234", "sample");
        probe.next = Proof{tick, true};
        sender.process(UF_REFRESH);
        sender.process(UF_KEY, 162, 1);
        sender.process(UF_KEY, 162, 0);
        check(sender.process(UF_KEY, 20, 1) && sender.process(UF_KEY, 20, 0), "caps not claimed");
        check(sends == 1 && frame == encode("1234", 0, Action::switchInputSource), "wrong outbound");
        for (auto code : frame) std::cout << code << ' ';
        std::cout << '\n';
        return std::cout ? 0 : 1;
    }
    check(argc == 1, "invalid arguments");
    Controller demo(probe);
    demo.process(UF_REFRESH);
    check(!ready && !remote && !sample, "isolation");
    demo.process(UF_CHOICE);
    check(reason == 2 && !ready, "fake isolated retry");
    demo.process(UF_PRESS);
    demo.process(UF_SAMPLE);
    demo.process(UF_CHOICE);
    check(ready && !remote && sample, "stale snapshot");
    demo.process(UF_RELEASE);
    demo.process(UF_CHOICE);
    check(remote && sample && !demo.process(UF_KEY, 20, 1), "sample intercepted");
    demo.process(UF_SAMPLE);
    check(!sample && !remote && !sends, "sample leaked");

    Controller reconnect(probe, "1234", "demo");
    probe.next = Proof{tick, false, true};
    check(!reconnect.process(UF_REFRESH) && !ready, "no connection yet");
    probe.next = Proof{tick, true};
    reconnect.process(UF_REFRESH);
    reconnect.process(UF_CHOICE);
    check(remote, "not connected");
    probe.next = Proof{tick, false};
    check(!reconnect.process(UF_REFRESH) && !ready, "transient failure ended pair");
    probe.next = Proof{tick, true};
    reconnect.process(UF_REFRESH);
    check(ready && !remote, "transient failure kept route");
    probe.next = Proof{tick, false, true};
    check(reconnect.process(UF_REFRESH) && !ready && reason == 10, "disconnect reused pair");
    probe.next = Proof{tick, true};
    reconnect.process(UF_REFRESH);
    reconnect.process(UF_CHOICE);
    check(!ready && !remote && !sends && reason == 10, "reconnect accepted old pair");
    probe.next.reset();

    for (int lost : {UF_BLUR, UF_DISCONNECTED}) {
        Controller missing(probe, "1234", "demo");
        probe.next = Proof{tick, true};
        missing.process(UF_REFRESH);
        missing.process(UF_CHOICE);
        check(remote, "no route before disconnect");
        focused = false;
        missing.process(lost);
        if (lost == UF_BLUR) {
            probe.next = Proof{tick, false, true};
            missing.process(UF_REFRESH);
        }
        check(!ready && !remote && reason == 10, "lost session while unfocused");
        focused = true;
        probe.next = Proof{tick, true};
        check(missing.process(UF_REFRESH) && reason == 10, "reconnected during blur");
        probe.next.reset();
    }

    for (bool blur : {false, true}) for (int delay : {901, 1500, 5000}) {
        Controller delayed(probe, "1234", "demo");
        probe.next = Proof{tick, true};
        delayed.process(UF_REFRESH);
        check(ready, "delayed fixture not ready");
        if (blur) { focused = false; delayed.process(UF_BLUR); }
        probe.next = Proof{tick, false, true};
        tick += delay;
        check(delayed.process(UF_REFRESH) && !ready && reason == 10, "late disconnect discarded");
        focused = true;
    }

    Controller latency(probe, "1234", "demo");
    tick = 1000;
    probe.next = Proof{tick, true};
    latency.process(UF_REFRESH);
    // 回调只相隔 30 ms，实际按住已超过半秒。高位记录钩子投递延迟。
    latency.process(UF_KEY, 163, 1 | (480 << 3));
    tick += 30;
    latency.process(UF_KEY, 163, 0);
    latency.process(UF_REFRESH);
    check(!remote, "long press shortened by callback delay");
    latency.process(UF_KEY, 162, 1 | (500 << 3));
    latency.process(UF_KEY, 162, 0);
    latency.process(UF_REFRESH);
    check(!remote, "expired event");
    Controller c(probe, "1234", "demo");
    auto arm = [&] {
        probe.next = Proof{tick, true};
        c.process(UF_REFRESH);
        check(ready && !remote, "not local");
        c.process(UF_KEY, 162, 1);
        c.process(UF_KEY, 162, 0);
        c.process(UF_REFRESH);
        check(remote, "tap");
    };
    injected = true;
    probe.next = Proof{tick, true};
    c.process(UF_REFRESH);
    check(!ready, "injected modifier during focus");
    injected = false;
    arm();
    c.process(UF_KEY, 162, 5);
    c.process(UF_KEY, 162, 0);
    c.process(UF_REFRESH);
    check(remote, "injected modifier plus Ctrl");
    c.process(UF_KEY, 164, 5);
    check(!c.process(UF_KEY, 9, 5), "injected modifier plus Alt+Tab");
    c.process(UF_KEY, 9, 0);
    c.process(UF_KEY, 164, 0);
    check(c.process(UF_KEY, 20, 1), "caps leak");
    focused = false;
    check(c.process(UF_KEY, 20, 0) && !sends, "focus loss");
    focused = true;
    arm();
    tick += 1500;
    check(!c.process(UF_KEY, 20, 1) && !sends, "stale status");
    c.process(UF_KEY, 20, 0);
    probe.next = Proof{tick - 901, true};
    c.process(UF_REFRESH);
    check(!ready, "delayed result");
    arm();
    probe.next = Proof{tick, false};
    c.process(UF_REFRESH);
    check(!remote && !ready, "target changed");
    arm();
    for (int i = 0; i < 4; ++i) {
        check(c.process(UF_KEY, 20, 1) && c.process(UF_KEY, 20, 0), "caps");
        check(sends == i + 1 && frame == encode("1234", i, Action::switchInputSource), "wrong slot");
        check(c.process(UF_REFRESH) == (i == 3), "expiry");
    }
    check(!ready && !remote && reason == 9, "last confirmation");
    check(!c.process(UF_KEY, 20, 1) && sends == 4, "extra dispatch");

    Controller fail(probe, "1234", "demo");
    probe.next = Proof{tick, true};
    fail.process(UF_REFRESH);
    fail.process(UF_CHOICE);
    fail.process(UF_KEY, 164, 1);
    accept = false;
    check(fail.process(UF_KEY, 9, 1) && !fail.process(UF_REFRESH), "drain missing");
    check(!remote && reason == 3 && fail.process(UF_KEY, 9, 3), "repeat leak");
    tick += 5001;
    check(fail.process(UF_KEY, 9, 3) && !fail.process(UF_REFRESH), "stopped on held Tab");
    tick += 4999;
    check(!fail.process(UF_REFRESH), "lost release timeout too early");
    ++tick;
    localHold = 83;
    check(fail.process(UF_REFRESH), "unbounded drain");
    localHold = 0;
    check(fail.process(UF_KEY, 9, 0) && fail.process(UF_REFRESH) && sends == 5, "failure retried");
    Controller timeout(probe, "1234", "demo");
    tick += 300000;
    check(timeout.process(UF_REFRESH) && !ready && reason == 4, "deadline");
    std::cout << "isolation, focus, target change, expiry, four slots, failure and drain passed\n";
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
