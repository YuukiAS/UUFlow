#include "inbound.hpp"
#include "workspace.hpp"
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <string>

using namespace uu;
static int checks;
#define CHECK(expr) do { ++checks; if (!(expr)) throw std::runtime_error(#expr); } while (0)

static constexpr Admission initial{7, 101, 202, 100, true, true, false};
static const Frame first = encode("1234", 0, Action::switchInputSource).value();
static const Delivery sample{7, 101, 202, 101, 130, false, first};

static void parity(const char* path) {
    std::ifstream input(path);
    std::string pair;
    int slot, action, rows = 0;
    while (input >> pair >> slot >> action) {
        Frame codes;
        for (auto& code : codes) CHECK(bool(input >> code));
        Inbound host;
        CHECK(host.begin(pair, initial, 100));
        for (int i = 0; i <= slot; ++i) {
            auto event = sample;
            event.frame = i == slot ? codes : *encode(pair, i, Action::switchApplication);
            event.start += 40 * i;
            event.end += 40 * i;
            CHECK(host.receive(event, initial, event.end) == (i == slot ? Action(action) : Action::switchApplication));
            CHECK(!host.receive(event, initial, event.end));
        }
        ++rows;
    }
    CHECK(rows == 480);
}

int main(int argc, char** argv) try {
    CHECK(argc == 2);
    CHECK((fit({-1920, -10, 1920, 1080}, 1024, 768) == Area{-1680, -10, 1440, 1080}));
    CHECK((fit({0, 0, 1080, 1920}, 1920, 1080) == Area{0, 656, 1080, 607}));
    CHECK(!fit({INT32_MAX, 0, 2, 1}, 1, 1));
    CHECK(!fit({0, 0, 640, 480}, 0, 1));
    CHECK(!fit({0, 0, 640, 480}, 65535, 1));
    parity(argv[1]);
    for (int i = 0; i < 13; ++i) {
        auto proof = initial;
        auto event = sample;
        Inbound host;
        CHECK(host.begin("1234", initial, 100));
        switch (i) {
        case 0: proof.control = false; break;
        case 1: proof.confirmed = false; break;
        case 2: proof.local = true; break;
        case 3: ++proof.sender; break;
        case 4: ++proof.host; break;
        case 5: ++proof.session; break;
        case 6: ++event.session; break;
        case 7: ++event.sender; break;
        case 8: ++event.host; break;
        case 9: event.forwarded = true; break;
        case 10: event.start = 100; break;
        case 11: event.end = 99; break;
        case 12: event.end = 160; break;
        }
        CHECK(!host.receive(event, proof, 150));
        if (i < 6) CHECK(!host.receive(sample, initial, 151));
        else CHECK(host.receive(sample, initial, 151) == Action::switchInputSource);
    }
    for (int i = 0; i < 6; ++i) {
        auto proof = initial;
        Inbound host;
        switch (i) {
        case 0: proof.session = 0; break;
        case 1: proof.host = proof.sender; break;
        case 2: proof.host = 0; break;
        case 3: proof.sender = 0; break;
        case 4: proof.measured = 101; break;
        case 5: proof.control = false; break;
        }
        CHECK(!host.begin("1234", proof, 100));
        CHECK(!host.receive(sample, initial, 140));
    }
    Inbound target;
    CHECK(!target.begin("1123", initial, 100));
    CHECK(target.begin("1234", initial, 100));
    CHECK(!target.begin("4321", initial, 100));
    auto wrong = sample;
    wrong.frame = *encode("4321", 0, Action::switchInputSource);
    CHECK(!target.receive(wrong, initial, 130));
    wrong.frame = *encode("1234", 1, Action::switchInputSource);
    CHECK(!target.receive(wrong, initial, 130));
    CHECK(!target.receive(sample, initial, 131));
    CHECK(!target.live());
    CHECK(!target.begin("1234", initial, 132));
    auto next = initial;
    next.session++;
    next.measured = 132;
    CHECK(target.begin("1234", next, 132));
    CHECK(!target.receive(sample, next, 140));
    CHECK(!target.receive(sample, initial, 140));
    CHECK(target.live());
    auto event = sample;
    event.session = next.session;
    event.start = 133;
    event.end = 533;
    CHECK(target.receive(event, next, 933) == Action::switchInputSource);
    target.stop(934);
    CHECK(!target.live());
    for (auto now : {530, 531, 1599, 1600}) {
        Inbound host;
        CHECK(host.begin("1234", initial, 100));
        CHECK(host.receive(sample, initial, now).has_value() == (now == 530));
        CHECK(host.live() == (now < 1600));
    }
    Router outbound;
    outbound.confirm();
    outbound.toggle();
    Inbound host;
    CHECK(host.begin("1234", initial, 100));
    CHECK(host.receive(sample, initial, 130) == Action::switchInputSource);
    auto replay = sample;
    replay.start += 40;
    replay.end += 40;
    CHECK(!host.receive(replay, initial, 170));
    replay.frame = *encode("1234", 1, Action::switchInputSource);
    CHECK(host.receive(replay, initial, 170) == Action::switchInputSource);
    CHECK(outbound.remote());
    host.stop(170);
    CHECK(outbound.remote());
    next.measured = 180;
    CHECK(host.begin("1234", next, 180));
    outbound.reset();
    CHECK(host.live());
    auto denial = next;
    denial.measured = 200;
    denial.control = false;
    Inbound inactive;
    CHECK(!inactive.observe(denial, 200));
    CHECK(!inactive.begin("1234", initial, 201));
    CHECK(!inactive.begin("1234", denial, 201));
    CHECK(!host.observe(denial, 200));
    ++next.session;
    CHECK(!host.begin("1234", next, 201));
    next.measured = 200;
    CHECK(!host.begin("1234", next, 201));
    next.measured = 201;
    CHECK(host.begin("1234", next, 201));
    host.stop(300);
    ++next.session;
    next.measured = 250;
    CHECK(!host.begin("1234", next, 301));
    denial.measured = 400;
    denial.session = next.session;
    CHECK(!host.observe(denial, 400));
    next.measured = 350;
    CHECK(!host.begin("1234", next, 401));
    next.measured = 401;
    CHECK(host.begin("1234", next, 401));
    CHECK(!outbound.ready());
    std::printf("%d host checks passed\n", checks);
} catch (const std::exception& e) {
    std::fprintf(stderr, "host failure: %s\n", e.what());
    return 1;
}
