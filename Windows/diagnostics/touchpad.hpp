#pragma once
#include <cstdint>
#include <initializer_list>

namespace touchpad {
// 诊断器没有键鼠发送接口。只在完整松手后给一次方向，第四指迟到也能撤销判定。
enum class Direction { none, left, right, up, down };
struct Contact {
    unsigned id;
    int x, y; // 各自轴量程的万分比
    bool tip, confidence;
};
struct Report {
    unsigned scan, total, used;
    Contact contacts[5];
};

class Gesture {
    Report frame{}, origin{};
    std::uintptr_t device = 0, focus = 0;
    std::uint64_t previous = 0, started = 0;
    struct Counted {
        std::uint64_t time;
        std::uintptr_t source, window;
        unsigned start, end;
    } last{};
    bool blocked = true, assembling = false, touching = false;
    unsigned afterGap = 0, uncertain = 0, lifted = 0, active[5]{}, activeCount = 0, scanDuration = 0;
    Direction motion = Direction::none;

    static Direction direction(int x, int y) {
        const int dx = x < 0 ? -x : x, dy = y < 0 ? -y : y;
        if (dx >= 1200 && dx > 2 * dy) return x > 0 ? Direction::right : Direction::left;
        if (dy >= 1200 && dy > 2 * dx) return y > 0 ? Direction::down : Direction::up;
        return Direction::none;
    }
    Direction reject(unsigned reported = 0) {
        // 坏帧不能证明先前按住的手指已松开。保留触点身份及上次计数，丢弃方向和拼到一半的报告。
        // 解码、扫描号和分片校验都可能早于写入 frame。可靠读到的多指数量仍要否决三指。
        if (reported >= 4 && reported <= 5 && reported > uncertain) uncertain = reported;
        if (frame.total >= 4 && frame.total > uncertain) uncertain = frame.total;
        accepted = false;
        blocked = true;
        assembling = false;
        touching = activeCount != 0 || uncertain != 0;
        origin = {};
        motion = Direction::none;
        lifted = scanDuration = 0;
        return Direction::none;
    }
    Direction complete(std::uint64_t now) {
        bool released = true;
        for (unsigned i = 0; i < frame.used; ++i) {
            const auto& c = frame.contacts[i];
            if (!c.confidence || c.x < 0 || c.y < 0 || c.x > 10000 || c.y > 10000) return reject();
            for (unsigned j = 0; j < i; ++j) if (c.id == frame.contacts[j].id) return reject();
            released = released && !c.tip;
        }
        // 多指断档后单独到达的松指可能只是旧手势的尾巴。重新看到按下时先等整组结束。
        if (afterGap) {
            if (released && frame.used < afterGap) return Direction::none;
            afterGap = 0;
        }
        // 首个多指报告也可能损坏，不能依赖其中的 ID。等同等数量的完整松开报告或真实断档。
        if (uncertain) {
            if (!released || frame.used < uncertain) return reject();
            uncertain = 0;
        }
        // 四指少报一个触点不能当作四指已经全部松开。之前的每个按下都需要同 ID 的后续报告。
        for (unsigned i = 0; i < activeCount; ++i) {
            bool found = false;
            for (unsigned j = 0; j < frame.used; ++j) found = found || frame.contacts[j].id == active[i];
            if (!found) {
                // 不能让重复的缺指报告把前一帧未松开的指头忘掉。等完整报告或断档后重新同步。
                blocked = true;
                return Direction::none;
            }
        }
        activeCount = 0;
        for (unsigned i = 0; i < frame.used; ++i)
            if (frame.contacts[i].tip) active[activeCount++] = frame.contacts[i].id;
        if (frame.used > 3 || scanDuration > 12000 || (origin.used && now - started > 1200)) blocked = true;
        if (!blocked && !origin.used && frame.used == 3 && !released) {
            for (unsigned i = 0; i < 3; ++i) if (!frame.contacts[i].tip) return reject();
            origin = frame;
            started = now;
            scanDuration = 0;
        }
        if (!blocked && origin.used) {
            unsigned seen = 0;
            Direction common = Direction::none;
            bool coherent = true;
            for (unsigned i = 0; i < frame.used; ++i) {
                const auto& c = frame.contacts[i];
                unsigned j = 0;
                while (j < 3 && origin.contacts[j].id != c.id) ++j;
                if (j == 3 || (lifted & (1u << j))) return reject();
                seen |= 1u << j;
                if (!c.tip) lifted |= 1u << j;
                const auto& from = origin.contacts[j];
                auto d = direction(c.x - from.x, c.y - from.y);
                if (lifted && c.tip && d != motion) return reject();
                if (i == 0) common = d;
                coherent = coherent && common == d;
            }
            if ((seen | lifted) != 7) return reject();
            if (lifted == 0) motion = coherent ? common : Direction::none;
            else if (!coherent || common != motion) return reject();
        }
        accepted = true;
        touching = !released;
        if (touching) return Direction::none;
        Direction result = !blocked && lifted == 7 && scanDuration >= 300 ? motion : Direction::none;
        // 空闲时允许设备时钟跳变，但一次 16 位回绕前不重复统计刚完成的同一对起止扫描号。
        if (result != Direction::none) {
            if (last.source == device && last.window == focus && last.start == origin.scan &&
                last.end == frame.scan && now - last.time < 6554) {
                result = Direction::none;
            } else {
                last = {now, device, focus, origin.scan, frame.scan};
            }
        }
        blocked = false;
        lifted = 0;
        motion = Direction::none;
        origin = {};
        scanDuration = 0;
        return result;
    }
public:
    bool accepted = false;
    bool pending() const { return assembling; }
    void cancel() { *this = Gesture{}; }

    void interrupt(unsigned& invalid, unsigned reported = 0) {
        if (pending()) ++invalid;
        reject(reported);
    }

    Direction read(const Report& p, std::uintptr_t source, std::uintptr_t window,
                   std::uint64_t now, unsigned limit) {
        accepted = false;
        if (!source || !window || limit < 4 || limit > 5 || p.total > limit ||
            p.scan > 65535 || !p.used || p.used > 5) return reject(p.total);
        if (device && (device != source || now < previous)) cancel();
        else if (device && focus != window) reject();
        if (device && now - previous > 150) {
            if (touching || assembling) {
                unsigned held = activeCount > uncertain ? activeCount : uncertain;
                if (assembling && frame.total > held) held = frame.total;
                const auto counted = last;
                cancel();
                last = counted;
                if (held >= 4) afterGap = held;
            } else device = 0;
        }
        // 重复和错序的报告仍然是设备活动。不能把重复报告持续的时间当成静默断档。
        previous = now;
        if (p.total) {
            // Scan Time 以 100 微秒为单位，允许 16 位时钟回绕。
            const unsigned delta = (p.scan - frame.scan) & 65535;
            if (device && !delta && !assembling) {
                // 同一时刻报出的触点数冲突时，不能让前三指的旧方向成立。
                if (touching || p.total != frame.total) return reject(p.total);
                return Direction::none;
            }
            if (assembling) return reject(p.total);
            if (device && delta > 1500) {
                // 时钟跳变先放弃旧方向，下一份完整报告可以重新同步。
                frame.scan = p.scan;
                return reject(p.total);
            }
            if (origin.used) scanDuration += delta;
            frame = {};
            frame.scan = p.scan;
            frame.total = p.total;
            assembling = true;
        } else if (!assembling || frame.scan != p.scan) return reject(p.total);
        if (frame.used + p.used > frame.total) return reject(p.total);
        device = source;
        focus = window;
        for (unsigned i = 0; i < p.used; ++i) frame.contacts[frame.used++] = p.contacts[i];
        if (frame.used < frame.total) return Direction::none;
        assembling = false;
        return complete(now);
    }
};
}
