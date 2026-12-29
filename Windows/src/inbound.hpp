#pragma once
#include "routing.hpp"

namespace uu {
// 由接收端的会话观察者独立确认。不能从收到的功能键、前台标题或配对顺序推断。
struct Admission {
    uint64_t session, sender, host, measured;
    bool confirmed, control, local;
    bool valid(uint64_t now) const {
        return confirmed && control && !local && session && sender && host && sender != host &&
               fresh(measured, now);
    }
};

struct Delivery {
    uint64_t session, sender, host;
    uint64_t start, end; // 接收端同一单调时钟下的首尾事件
    bool forwarded;
    Frame frame;
};

// 与出站 Router 没有相互调用。交给执行端前即消费序号，执行失败也不能重发。
class Inbound {
    Admission grant{};
    std::array<char, 4> pair{};
    uint64_t since = 0, latest = 0, received = 0;
    int next = 0;
    bool active = false, stopped = false;

public:
    Inbound() = default;
    Inbound(const Inbound&) = delete;
    Inbound& operator=(const Inbound&) = delete;

    bool begin(std::string_view code, Admission proof, uint64_t now) {
        if (active || proof.session <= grant.session || !proof.valid(now) || now < latest ||
            (stopped && proof.measured <= latest) ||
            !encode(code, 0, Action::switchApplication)) return false;
        grant = proof;
        code.copy(pair.data(), pair.size());
        since = latest = received = now;
        next = 0;
        active = true;
        return true;
    }

    bool live() const { return active; }
    void stop(uint64_t now) {
        if (now > latest) latest = now;
        stopped = true;
        active = false;
    }

    bool observe(Admission proof, uint64_t now) {
        if (!active) {
            if (!proof.valid(now)) stop(now);
            return false;
        }
        if (!proof.valid(now) || proof.session != grant.session || proof.sender != grant.sender ||
            proof.host != grant.host || proof.measured < grant.measured || now < latest ||
            !fresh(grant.measured, now) || now - since >= 300000) {
            stop(now);
            return false;
        }
        latest = now;
        grant = proof;
        return true;
    }

    std::optional<Action> receive(const Delivery& event, Admission proof, uint64_t now) {
        // 旧管道的回调不能撤销新一轮。现场独立权限变更由 observe 立即处理。
        if (event.session != grant.session || event.sender != grant.sender || event.host != grant.host ||
            !observe(proof, now) || event.forwarded || event.start <= received || event.end < event.start ||
            event.end > now || event.end - event.start > 400 || now - event.end > 400) return {};
        const std::string_view code(pair.data(), pair.size());
        for (int slot = next; slot < 4; ++slot) {
            for (int index = 0; index < 5; ++index) {
                auto action = Action(index);
                if (encode(code, slot, action) != event.frame) continue;
                if (slot != next) { stop(now); return {}; }
                received = event.end;
                if (++next == 4) stop(now);
                return action;
            }
        }
        return {};
    }
};
}
