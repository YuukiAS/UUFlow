#include "routing.hpp"
#include <iostream>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <set>

using namespace uu;
static void check(bool condition, const std::string& reason) {
    if (!condition) throw std::runtime_error(reason);
}

static void routes(const std::string& path) {
    std::ifstream input(path);
    std::set<std::string> names;
    for (std::string row; std::getline(input, row);) {
        if (row.empty() || row.front() == '#') continue;
        std::istringstream fields(row);
        std::string name, start, end, decisions, actual;
        fields >> name >> start >> end >> decisions;
        check(names.insert(name).second, "duplicate scenario");
        Router router;
        router.confirm();
        if (start == "R") router.toggle();
        bool mouse = false;
        uint64_t tick = 0;
        for (std::string e; fields >> e;) {
            tick += 10;
            if (e == "wait") tick += 500;
            else if (e == "short") tick += 479;
            else if (e == "boundary") tick += 480;
            else if (e == "mouse") mouse = true;
            else if (e == "cancel") router.cancelTap();
            else if (e == "blur") router.reset();
            else if (e == "focus") router.confirm();
            else {
                auto result = router.key(std::stoi(e.substr(1)), e.front() != '-', tick, e.front() == 'r', mouse);
                if (result.action) {
                    check(router.claim(result) && !router.claim(result), name + ": duplicate");
                    actual += char('0' + int(*result.action));
                } else actual += result.consume ? 'c' : 'p';
            }
        }
        check(decisions == actual && router.remote() == (end == "R") && !router.draining(), name);
    }
    check(names.size() == 39, "missing route data");
    std::cout << names.size() << " routes passed\n";
}

static void frames(const std::string& path) {
    std::ifstream input(path);
    std::set<Frame> unique;
    std::string pair;
    int slot, intent;
    while (input >> pair >> slot >> intent) {
        Frame expected;
        for (auto& code : expected) check(bool(input >> code), "partial frame");
        check(unique.insert(expected).second, "duplicate frame");
        check(encode(pair, slot, Action(intent)) == expected, "wrong action frame");
    }
    check(unique.size() == 480, "missing frames");
    check(!encode("1111", 0, Action::region) && !encode("1234", 4, Action::region), "pair bounds");
    std::cout << unique.size() << " frames passed\n";
}

static void recovery() {
    Router router, other;
    Router delayed;
    delayed.confirm();
    delayed.toggle();
    delayed.key(20, true, 0);
    auto a = delayed.key(20, false, 10);
    delayed.key(20, true, 20);
    auto b = delayed.key(20, false, 30);
    check(!delayed.claim(a) && delayed.claim(b), "delayed claim");
    router.confirm();
    router.toggle();
    other.confirm();
    other.toggle();
    router.key(164, true, 10);
    auto old = router.key(9, true, 20);
    check(old.action && !other.claim(old), "request from other instance");
    const auto view = router.view();
    router.reset();
    router.confirm();
    check(!router.choose(view) && !router.claim(old) && !router.remote(), "reconnect");
    check(router.key(9, false, 30).consume && !router.draining(), "lost tail");
    router.confirm({162});
    router.key(162, false, 100);
    check(!router.remote(), "held on focus");
    check(fresh(1000, 2499) && !fresh(1000, 2500) && !fresh(1000, 999), "expiry");
    std::cout << "recovery and expiry passed\n";
}

int main(int argc, char** argv) try {
    check(argc == 2, "contract directory");
    routes(std::string(argv[1]) + "/routes.txt");
    frames(std::string(argv[1]) + "/frames.txt");
    recovery();
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
