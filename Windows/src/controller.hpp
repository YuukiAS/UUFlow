#pragma once
#include "routing.hpp"
#include "WindowsTray.h"
#include <string>

namespace uu {
struct Proof { uint64_t measured; bool valid; bool disconnected = false; };
struct Probe {
    virtual uint64_t now() = 0;
    virtual void cancel() = 0;
    virtual std::optional<Proof> poll() = 0;
    virtual ~Probe() = default;
};

class Controller {
public:
    explicit Controller(Probe& status, std::string pair = {}, std::string label = {});
    int process(int kind, int key = 0, int flags = 0);
private:
    Probe& probe;
    const std::string pair, label;
    const bool isolated;
    const uint64_t deadline;
    Router router;
    int reason = 6, count = 0, logged = 0, posted = 0;
    bool sample = false, stopped = false, sent = false, confirmed = false;
    std::optional<uint64_t> focusedSince;
    Router::View displayed;
    std::optional<Router::View> pressed;
    std::optional<uint64_t> measured, drainStart;

    void drop(int code);
    void guardFocus();
    void refresh();
    int event(int key, int flags);
    void present();
    bool canStop();
};
}
