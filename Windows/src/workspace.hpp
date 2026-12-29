#pragma once
#include <cstdint>
#include <memory>
#include <optional>

namespace uu {
struct Area {
    int x, y, width, height;
    bool operator==(const Area&) const = default;
};

// 只适配工作区内容，不能改动显示器模式。屏幕原点可能在主屏左侧或上方。
constexpr std::optional<Area> fit(Area available, int width, int height) {
    if (width <= 0 || height <= 0 || width > 65535 || height > 65535 ||
        available.width <= 0 || available.height <= 0 ||
        available.width > 65535 || available.height > 65535 ||
        int64_t(available.x) + available.width > INT32_MAX ||
        int64_t(available.y) + available.height > INT32_MAX) return {};
    int w = available.width, h = available.height;
    if (int64_t(width) * h > int64_t(height) * w) h = int(int64_t(height) * w / width);
    else w = int(int64_t(width) * h / height);
    if (!w || !h) return {};
    return Area{available.x + (available.width - w) / 2, available.y + (available.height - h) / 2, w, h};
}

// 样例只允许自己的两个编辑框，任何外部窗口句柄都不能传入。
class Workspace {
    struct Native;
    std::unique_ptr<Native> native;
    int selected = 0;
    Area content{};
public:
    Workspace();
    Workspace(const Workspace&) = delete;
    Workspace& operator=(const Workspace&) = delete;
    ~Workspace();
    static constexpr Area canvas{0, 0, 960, 640};
    bool open(int width = 1920, int height = 1080);
    Area area() const { return content; }
    bool toggle();
    int current() const { return selected + 1; }
    bool restore();
    bool restored() const;
};
}
