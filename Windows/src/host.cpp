// 仅限独立进程联调。工作区只可使用本进程创建的隐藏样例窗口。
#include "inbound.hpp"
#include "workspace.hpp"
#include <charconv>
#include <cstdio>
#include <cstring>
#ifdef _WIN32
#include <windows.h>
#else
#include <chrono>
#include <poll.h>
#include <unistd.h>
#endif

namespace {
// 只解释样例画幅，不接收屏号、设备身份或用户窗口句柄。
bool parseSize(const char* value, int& width, int& height) {
    const char* end = value + std::strlen(value);
    const auto x = std::from_chars(value, end, width);
    if (x.ec != std::errc{} || x.ptr == end || *x.ptr != 'x' || width < 1 || width > 65535) return false;
    const auto y = std::from_chars(x.ptr + 1, end, height);
    return y.ec == std::errc{} && y.ptr == end && uu::fit(uu::Workspace::canvas, width, height).has_value();
}

uint64_t clockMs() {
#ifdef _WIN32
    return GetTickCount64();
#else
    using namespace std::chrono;
    return uint64_t(duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count());
#endif
}

// 不等发送端主动断管。半帧、卡住的写端也要在观察到的权限到期时归还样例。
enum class Read { frame, ended, failed, malformed, timeout };

Read readFrame(uu::Frame& frame, uint64_t start, uint64_t& first) {
    char row[26]{};
    size_t n = 0;
    while (n < sizeof(row)) {
        const uint64_t elapsed = clockMs() - start;
        if (elapsed >= 1500) return Read::timeout;
#ifdef _WIN32
        HANDLE pipe = GetStdHandle(STD_INPUT_HANDLE);
        DWORD count = 0;
        if (!PeekNamedPipe(pipe, nullptr, 0, nullptr, &count, nullptr)) {
            if (GetLastError() == ERROR_BROKEN_PIPE) return n ? Read::malformed : Read::ended;
            return Read::failed;
        }
        if (!count) { Sleep(5); continue; }
        if (!ReadFile(pipe, &row[n], 1, &count, nullptr) || count != 1) return Read::failed;
#else
        pollfd input{STDIN_FILENO, POLLIN, 0};
        int ready = poll(&input, 1, int(1500 - elapsed));
        if (ready < 0) return Read::failed;
        if (!ready) return Read::timeout;
        auto count = read(STDIN_FILENO, &row[n], 1);
        if (count < 0) return Read::failed;
        if (!count) return n ? Read::malformed : Read::ended;
#endif
        if (n == 0) first = clockMs();
        if (row[n++] == '\n') break;
    }
    if (!(n == 25 || (n == 26 && row[24] == '\r')) || row[n - 1] != '\n') return Read::malformed;
    size_t offset = 0;
    for (int32_t& code : frame) {
        int a = row[offset++], b = row[offset++];
        if (a < '1' || a > '2' || b < '0' || b > '9' || row[offset++] != ' ') return Read::malformed;
        code = (a - '0') * 10 + b - '0';
        if (code < 13 || code > 20) return Read::malformed;
    }
    return Read::frame;
}
}

int main(int argc, char** argv) {
    if (argc != 2 && argc != 3) return 2;
    const bool work = std::strcmp(argv[1], "--workspace") == 0;
    if (!work && std::strcmp(argv[1], "--isolated") != 0) return 2;
    int width = 1920, height = 1080;
    if (argc == 3 && (!work || !parseSize(argv[2], width, height))) return 2;
    uu::Workspace windows;
    if (work && !windows.open(width, height)) return 9;
    uu::Inbound host;
    const auto start = clockMs();
    const uu::Admission proof{1, 101, 202, start, true, true, false};
    if (!host.begin("1234", proof, start)) return 3;
    char input = 'A';
    const char saved = input;
    int applied = 0, status = 0;
    for (;;) {
        uint64_t before = 0;
        uu::Frame frame{};
        auto read = readFrame(frame, start, before);
        if (read == Read::ended) { if (!applied) status = 4; break; }
        if (read == Read::failed) { status = 4; break; }
        if (read == Read::malformed) { status = 5; break; }
        if (read == Read::timeout) { status = 8; break; }
        // 同一毫秒内到达的几条测试消息使用独立的逻辑时刻，超时仍按进程时钟计算。
        const auto after = clockMs();
        const uint64_t offset = uint64_t(applied + 1);
        const uu::Delivery request{1, 101, 202, before + offset, after + offset, false, frame};
        auto expected = work ? uu::Action::switchApplication : uu::Action::switchInputSource;
        if (host.receive(request, proof, after + offset) != expected) {
            status = 6;
            break;
        }
        int written;
        if (work) {
            if (!windows.toggle()) { status = 9; break; }
            if (!applied && argc == 3) {
                const auto area = windows.area();
                if (std::printf("area=%dx%d+%d+%d\n", area.width, area.height, area.x, area.y) < 0) {
                    status = 7;
                    break;
                }
            }
            written = std::printf("slot=%d window=%d\n", ++applied, windows.current());
        } else {
            input = input == 'A' ? 'B' : 'A';
            written = std::printf("slot=%d input=%c\n", ++applied, input);
        }
        if (written < 0 || std::fflush(stdout)) {
            status = 7;
            break;
        }
        // 最后一个允许的动作已处理。发端即使还持有管道，也立即归还样例。
        if (!host.live()) break;
    }
    host.stop(clockMs());
    if (work) {
        if (!windows.restore() || !windows.restored()) return 10;
        if (std::printf("restored=%d applied=%d\n", windows.current(), applied) < 0 || std::fflush(stdout)) return 7;
        return status;
    }
    input = saved;
    if (std::printf("restored=%c applied=%d\n", input, applied) < 0 || std::fflush(stdout)) return 7;
    return status;
}
