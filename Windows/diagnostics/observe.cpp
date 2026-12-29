// 独立诊断。只输出相对时间、匿名窗口关系及光标状态，不读输入或窗口标题。
#include <windows.h>
#include <cstdio>
#include <cwchar>
#include "pointer.hpp"

namespace {
struct Target {
    HWND root;
    DWORD pid;
    bool operator==(const Target&) const = default;
};
Target known[26]{};
wchar_t directory[1024]{};

bool findDirectory() {
    wchar_t root[800]{};
    DWORD bytes = sizeof(root);
    auto query = [&](DWORD view) {
        bytes = sizeof(root);
        return RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Netease\\GameViewerSetup", L"instDir",
                            RRF_RT_REG_SZ | view, nullptr, root, &bytes);
    };
    auto status = query(RRF_SUBKEY_WOW6464KEY);
    if (status == ERROR_FILE_NOT_FOUND) status = query(RRF_SUBKEY_WOW6432KEY);
    if (status != ERROR_SUCCESS) return false;
    auto n = std::wcslen(root);
    if (n && root[n-1] == L'\\') root[--n] = 0;
    return n > 2 && std::swprintf(directory, 1024, L"%ls\\bin\\", root) > 0;
}

// 同一进程可以有多个根窗，代号不代表远端屏号。
char identify(HWND window) {
    if (!window) return '?';
    Target target{GetAncestor(window, GA_ROOT), 0};
    if (!target.root || !GetWindowThreadProcessId(target.root, &target.pid)) return '?';
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, target.pid);
    if (!process) return '?';
    wchar_t path[1024]{};
    DWORD size = 1024;
    BOOL read = QueryFullProcessImageNameW(process, 0, path, &size);
    CloseHandle(process);
    if (!read) return '?';
    auto n = std::wcslen(directory);
    if (size <= n + 4 || _wcsnicmp(path, directory, n) || std::wcspbrk(path+n, L"/\\:") ||
        _wcsicmp(path + size - 4, L".exe")) return '-';
    for (int i = 0; i < 26; ++i) {
        if (!known[i].root) known[i] = target;
        if (known[i] == target) return static_cast<char>('A'+i);
    }
    return '?';
}

char clipped() {
    RECT r{};
    if (!GetClipCursor(&r)) return '?';
    long x = GetSystemMetrics(SM_XVIRTUALSCREEN), y = GetSystemMetrics(SM_YVIRTUALSCREEN);
    return pointer::restriction({r.left, r.top, r.right, r.bottom},
                                {x, y, x + GetSystemMetrics(SM_CXVIRTUALSCREEN), y + GetSystemMetrics(SM_CYVIRTUALSCREEN)});
}

pointer::State observe() {
    HWND fg = GetForegroundWindow();
    CURSORINFO cursor{};
    cursor.cbSize = sizeof(cursor);
    bool read = GetCursorInfo(&cursor) != FALSE;
    HWND over = read ? WindowFromPoint(cursor.ptScreenPos) : nullptr;
    char front = identify(fg), hover = identify(over);
    GUITHREADINFO gui{};
    gui.cbSize = sizeof(gui);
    DWORD thread = fg ? GetWindowThreadProcessId(fg, nullptr) : 0;
    bool valid = pointer::identified(front) && thread && GetGUIThreadInfo(thread, &gui);
    auto belongs = [fg](HWND w) { return w && GetAncestor(w, GA_ROOT) == fg; };
    char restriction = clipped();
    if (GetForegroundWindow() != fg) return {'?', '?'};
    return pointer::sample(front, hover, valid, gui.hwndActive == fg, belongs(gui.hwndFocus),
                           belongs(gui.hwndCapture), pointer::visibility(read, cursor.flags), restriction);
}
}

int main(int argc, char**) {
    if (argc != 1) return 2;
    if (!findDirectory()) { std::puts("installation=unknown"); return 3; }
    if (!SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) {
        std::puts("dpi=unknown"); return 4;
    }
    std::puts("ms front hover active focus capture cursor clipped");
    auto start = GetTickCount64();
    pointer::State last{};
    bool seen = false, first = true;
    while (GetTickCount64()-start < 20000) {
        auto elapsed = GetTickCount64()-start;
        auto s = observe();
        if (first || s != last) {
            std::printf("%llu %c %c %c %c %c %c %c\n", static_cast<unsigned long long>(elapsed),
                        s.foreground, s.hover, s.active, s.focus, s.capture, s.cursor, s.clipped);
            if (std::fflush(stdout) != 0) return 5;
            last = s;
            first = false;
        }
        seen |= pointer::identified(s.foreground) || pointer::identified(s.hover);
        Sleep(100);
    }
    std::puts(seen ? "observed" : "no-target");
    return seen ? 0 : 6;
}
