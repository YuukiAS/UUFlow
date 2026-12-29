// 仅限独立进程联调。样例会话没有任何真实输入源、窗口、显示器或发送端的句柄。
#include "inbound.hpp"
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
    if (argc != 2 || std::strcmp(argv[1], "--isolated") != 0) return 2;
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
        if (host.receive(request, proof, after + offset) != uu::Action::switchInputSource) {
            status = 6;
            break;
        }
        input = input == 'A' ? 'B' : 'A';
        if (std::printf("slot=%d input=%c\n", ++applied, input) < 0 || std::fflush(stdout)) {
            status = 7;
            break;
        }
    }
    host.stop(clockMs());
    input = saved;
    if (std::printf("restored=%c applied=%d\n", input, applied) < 0 || std::fflush(stdout)) return 7;
    return status;
}
