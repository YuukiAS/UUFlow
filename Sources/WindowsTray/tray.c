#define WIN32_LEAN_AND_MEAN
#define UNICODE
#define _UNICODE
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <stdint.h>
#include <wchar.h>
#include "WindowsTray.h"

enum { TRAY = WM_APP + 1, CHANGE = 100, SAMPLE, QUIT };
static UFHandler dispatch;
static HWND panel, line[16], change, sample, target, focusWindow, focusRoot, tips;
static WNDPROC buttonProc;
static wchar_t focusClass[256];
static DWORD targetPid, focusPid;
static HHOOK keyboard, pointer;
static unsigned injectedModifiers;
static HWINEVENTHOOK foreground;
static NOTIFYICONDATAW icon;
static UINT recreate;
static HFONT normal, bold, large;
static HBRUSH background;
static COLORREF ink, paper;
static wchar_t title[512], fullPath[1024], label[512];
static char cli[4096];
static BOOL active, testing, held[256], dark, isolated, closing;
static int scale, localCaps = -1;
static const wchar_t *const reasons[] = {
    L"单击 Control 切换，组合键保持原去向", L"隔离试用，只模拟快捷键去向",
    L"尚未指定远控窗口，快捷键留在本机", L"转发异常，已回本机",
    L"试用已结束，已回本机", L"远控窗口已失焦，已回本机",
    L"无法确认远端，已回本机", L"远端操作待确认", L"仍无法确认远端，保持本机",
    L"已回本机，上次远端操作待确认", L"连接已变，请在两端重新配对"
};

static int px(int units) { return MulDiv(units, scale, 96); }
static BOOL decode(const char *src, wchar_t *dst, int limit) {
    return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, src, -1, dst, limit) != 0;
}

static BOOL configure(const char *window, const char *executable) {
    wchar_t root[800] = {0}, command[1024], expected[1024];
    DWORD size = sizeof(root);
    if (!decode(window, title, 512) || !decode(executable, fullPath, 1024)) return FALSE;
    if (!title[0] || !fullPath[0]) return FALSE;
    LSTATUS rc = RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Netease\\GameViewerSetup",
                              L"instDir", RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY, NULL, root, &size);
    if (rc == ERROR_FILE_NOT_FOUND) {
        size = sizeof(root);
        rc = RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Netease\\GameViewerSetup", L"instDir",
                          RRF_RT_REG_SZ | RRF_SUBKEY_WOW6432KEY, NULL, root, &size);
    }
    if (rc != ERROR_SUCCESS || !root[0]) return FALSE;
    size_t n = wcslen(root);
    if (root[n-1] == L'\\') root[n-1] = 0;
    if (swprintf(command, 1024, L"%ls\\bin\\uuyc-cli.exe", root) < 0 ||
        swprintf(expected, 1024, L"%ls\\bin\\", root) < 0 ||
        _wcsnicmp(fullPath, expected, wcslen(expected)) != 0) return FALSE;
    const wchar_t *leaf = fullPath + wcslen(expected);
    if (!*leaf || wcspbrk(leaf, L"/\\:") || wcsstr(leaf, L"..") || wcslen(leaf) < 5 ||
        _wcsicmp(leaf + wcslen(leaf)-4, L".exe") != 0) return FALSE;
    return GetFileAttributesW(command) != INVALID_FILE_ATTRIBUTES &&
        WideCharToMultiByte(CP_UTF8, 0, command, -1, cli, sizeof(cli), NULL, NULL) > 0;
}

const char *uf_cli(void) { return cli[0] ? cli : NULL; }
int32_t uf_injected(void) { return injectedModifiers != 0; }
int32_t uf_down(int32_t vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
uint64_t uf_clock(void) { return GetTickCount64(); }

static BOOL match(HWND hwnd, DWORD *pid) {
    wchar_t current[513], image[1024];
    DWORD length = 1024;
    if (!active || !hwnd || !IsWindowVisible(hwnd) || IsIconic(hwnd) || GetAncestor(hwnd, GA_ROOT) != hwnd ||
        !GetWindowThreadProcessId(hwnd, pid) || *pid == GetCurrentProcessId() ||
        !GetWindowTextW(hwnd, current, 513) || wcscmp(current, title) != 0) return FALSE;
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, *pid);
    if (!process) return FALSE;
    BOOL ok = QueryFullProcessImageNameW(process, 0, image, &length) && !_wcsicmp(image, fullPath);
    CloseHandle(process);
    return ok;
}

int32_t uf_focused(void) {
    DWORD pid = 0;
    if (!target || GetForegroundWindow() != target || !match(target, &pid) || pid != targetPid) return 0;
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    if (!GetGUIThreadInfo(0, &info) || info.hwndActive != target || !info.hwndFocus ||
        GetAncestor(info.hwndFocus, GA_ROOT) != target ||
        info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE | GUI_INMOVESIZE)) return 0;
    wchar_t kind[256];
    DWORD owner = 0;
    if (!GetWindowThreadProcessId(info.hwndFocus, &owner) || owner != pid) return 0;
    if (focusClass[0]) {
        if (!GetClassNameW(info.hwndFocus, kind, 256) || wcscmp(kind, focusClass)) return 0;
    } else if (info.hwndFocus != target) return 0;
    // 单轮只认首次确认的操控控件。聊天框和同名子窗口不可接力。
    if (!focusWindow) { focusWindow = info.hwndFocus; focusPid = pid; focusRoot = target; }
    return focusPid == pid && focusRoot == target && focusWindow == info.hwndFocus;
}

// 只向已匹配的窗口发送保留功能键。PostMessage 成功也不能当作远端执行。
int32_t uf_send(const int32_t *keys, int32_t count) {
    return uf_send_until(keys, count, GetTickCount64() + 400);
}

int32_t uf_send_until(const int32_t *keys, int32_t count, uint64_t deadline) {
    if (!keys || count != 8 || keys[0] != 13) return 0;
    for (int i=1; i<count; i++) {
        if (keys[i] < 14 || keys[i] > 20 || keys[i] == keys[i-1]) return 0;
    }
    for (int i=0; i<count; i++) {
        if (GetTickCount64() >= deadline || !uf_focused()) return 0;
        UINT vk = VK_F1 + keys[i] - 1;
        LPARAM data = 1 | ((LPARAM)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC) << 16);
        if (GetTickCount64() >= deadline) return 0;
        if (!PostMessageW(focusWindow, WM_KEYDOWN, vk, data)) return 0;
        if (!PostMessageW(focusWindow, WM_KEYUP, vk, data | (LPARAM)0xc0000000u)) return 0;
    }
    return 1;
}

static void lose(void) {
    target = NULL;
    targetPid = 0;
    dispatch(UF_BLUR, 0, 0);
}
static void CALLBACK focusChanged(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG object, LONG child, DWORD thread, DWORD at) {
    (void)hook; (void)event; (void)object; (void)child; (void)thread; (void)at;
    if (hwnd != target && target) lose();
}
static LRESULT CALLBACK onKey(int n, WPARAM w, LPARAM l) {
    if (n == HC_ACTION) {
        const KBDLLHOOKSTRUCT *e = (const KBDLLHOOKSTRUCT *)l;
        int vk = (int)e->vkCode;
        const BOOL down = (w == WM_KEYDOWN || w == WM_SYSKEYDOWN);
        if (e->flags & LLKHF_INJECTED) {
            // 只跟踪合成修饰键，避免把 AltGr 等组合误作实体单击。
            if (vk >= VK_LSHIFT && vk <= VK_RMENU) {
                unsigned bit = 1u << (vk - VK_LSHIFT);
                if (down) injectedModifiers |= bit; else injectedModifiers &= ~bit;
            } else if (vk == VK_LWIN || vk == VK_RWIN) {
                unsigned bit = 1u << (6 + vk - VK_LWIN);
                if (down) injectedModifiers |= bit; else injectedModifiers &= ~bit;
            }
            dispatch(UF_MOUSE, 0, 0);
        } else if (vk > 0 && vk < 256) {
            int mask = (down ? 1 : 0) | (down && held[vk] ? 2 : 0) | (injectedModifiers ? 4 : 0);
            // 低 32 位与消息时间同一计时基准。跨回绕只保留至多 500 ms 延迟。
            DWORD age = GetTickCount() - e->time;
            mask |= (int)((age < 500 ? age : 500) << 3);
            held[vk] = down;
            if (dispatch(UF_KEY, vk, mask)) return 1;
        }
    }
    return CallNextHookEx(NULL, n, w, l);
}

static LRESULT CALLBACK onMouse(int n, WPARAM w, LPARAM l) {
    if (n == HC_ACTION && (w == WM_LBUTTONDOWN || w == WM_RBUTTONDOWN || w == WM_MBUTTONDOWN ||
                           w == WM_XBUTTONDOWN || w == WM_MOUSEWHEEL || w == WM_MOUSEHWHEEL))
        dispatch(UF_MOUSE, 0, 0);
    return CallNextHookEx(NULL, n, w, l);
}

static void stopHooks(void) {
    active = FALSE;
    if (keyboard) UnhookWindowsHookEx(keyboard);
    if (pointer) UnhookWindowsHookEx(pointer);
    if (foreground) UnhookWinEvent(foreground);
    keyboard = pointer = NULL;
    foreground = NULL;
    target = NULL;
    ZeroMemory(held, sizeof(held));
}

static HWND control(const wchar_t *kind, const wchar_t *text, int x, int y, int width, int height,
                    int flags, int id, HFONT font) {
    HWND child = CreateWindowExW(0, kind, text, WS_CHILD | WS_VISIBLE | flags,
                               px(x), px(y), px(width), px(height), panel, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
    if (child) SendMessageW(child, WM_SETFONT, (WPARAM)font, FALSE);
    return child;
}

static HFONT font(int size, int weight) {
    return CreateFontW(-px(size), 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET, 0, 0,
                       CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei UI");
}

static LRESULT CALLBACK guardButton(HWND window, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_LBUTTONDOWN || (msg == WM_KEYDOWN && w == VK_SPACE)) dispatch(UF_PRESS, 0, 0);
    LRESULT result = CallWindowProcW(buttonProc, window, msg, w, l);
    if (msg == WM_LBUTTONUP || (msg == WM_KEYUP && w == VK_SPACE) || msg == WM_CANCELMODE)
        dispatch(UF_RELEASE, 0, 0);
    return result;
}

static TTTOOLINFOW nameTip(HWND child, wchar_t *value) {
    TTTOOLINFOW tool = { .cbSize = TTTOOLINFOW_V2_SIZE, .uFlags = TTF_IDISHWND | TTF_SUBCLASS,
                         .hwnd = panel, .uId = (UINT_PTR)child, .lpszText = value };
    return tool;
}

static BOOL setup(void) {
    DWORD light = 1, bytes = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &bytes);
    dark = light == 0;
    DwmSetWindowAttribute(panel, 20, &dark, sizeof(dark));
    paper = dark ? RGB(32,32,32) : RGB(250,250,250);
    ink = dark ? RGB(245,245,245) : RGB(31,31,31);
    background = CreateSolidBrush(paper);
    normal = font(14, FW_NORMAL); bold = font(14, FW_SEMIBOLD); large = font(21, FW_SEMIBOLD);
    if (!background || !normal || !bold || !large) return FALSE;
    line[0] = control(L"STATIC", L"UUFlow", 46, 13, 165, 26, 0, 0, bold);
    line[1] = control(L"STATIC", L"按键转发待验", 213, 13, 111, 26, SS_RIGHT, 0, normal);
    line[2] = control(L"STATIC", L"系统快捷键去向", 20, 55, 114, 23, 0, 0, normal);
    line[13] = control(L"STATIC", L"", 136, 55, 188, 23, SS_RIGHT | SS_NOPREFIX | SS_ENDELLIPSIS | SS_NOTIFY, 0, normal);
    line[3] = control(L"STATIC", L"", 20, 78, 304, 33, SS_ENDELLIPSIS | SS_NOPREFIX | SS_NOTIFY, 0, large);
    line[4] = control(L"STATIC", L"", 20, 111, 304, 41, SS_NOPREFIX, 0, normal);
    const wchar_t *keys[] = { L"画面来源", L"远端 Mac 按键映射", L"远端输入源", L"本机大写" };
    for (int i=0; i<4; i++) {
        int y = 164 + 43*i;
        line[5+2*i] = control(L"STATIC", keys[i], 20, y, 175, 26, 0, 0, normal);
        line[6+2*i] = control(L"STATIC", L"待确认", 199, y, 125, 26, SS_RIGHT, 0, bold);
    }
    for (int i=0; i<14; i++) if (!line[i]) return FALSE;
    INITCOMMONCONTROLSEX classes = { sizeof(classes), ICC_WIN95_CLASSES };
    if (!InitCommonControlsEx(&classes)) return FALSE;
    tips = CreateWindowExW(WS_EX_TOPMOST | WS_EX_NOACTIVATE, TOOLTIPS_CLASSW, NULL,
                           WS_POPUP | TTS_ALWAYSTIP | TTS_NOPREFIX, 0, 0, 0, 0, panel, NULL, GetModuleHandleW(NULL), NULL);
    if (!tips) return FALSE;
    SendMessageW(tips, TTM_SETMAXTIPWIDTH, 0, px(320));
    for (int i=3; i<=13; i+=10) {
        TTTOOLINFOW tool = nameTip(line[i], L"");
        if (!SendMessageW(tips, TTM_ADDTOOLW, 0, (LPARAM)&tool)) return FALSE;
    }
    change = control(L"BUTTON", L"重新确认，保持本机", 16, 337, 312, 37, WS_TABSTOP, CHANGE, bold);
    if (!change) return FALSE;
    buttonProc = (WNDPROC)SetWindowLongPtrW(change, GWLP_WNDPROC, (LONG_PTR)guardButton);
    if (!buttonProc) return FALSE;
    if (isolated) sample = control(L"BUTTON", L"开始隔离试用", 16, 388, 145, 32, WS_TABSTOP, SAMPLE, normal);
    return change && (!isolated || sample) && control(L"BUTTON", L"退出 UUFlow", 178, 388, 150, 32, WS_TABSTOP, QUIT, normal);
}

static void text(HWND child, const wchar_t *value) {
    wchar_t old[640];
    GetWindowTextW(child, old, 640);
    if (!wcscmp(old, value)) return;
    SetWindowTextW(child, value);
    if (child == line[3] || child == line[13]) {
        // 设备名最长 200 字。两处省略的标签都可悬停核对全名，失焦后同步撤去。
        static wchar_t labels[2][640];
        wchar_t *full = labels[child == line[13]];
        wcscpy_s(full, 640, value);
        TTTOOLINFOW tool = nameTip(child, full);
        SendMessageW(tips, TTM_POP, 0, 0);
        SendMessageW(tips, TTM_UPDATETIPTEXTW, 0, (LPARAM)&tool);
    }
}

void uf_display(int32_t ready, int32_t remote, int32_t demo, const char *name, int32_t reason) {
    wchar_t headline[630];
    if (!decode(name, label, 512)) label[0] = 0;
    swprintf(headline, 630, L"%ls　%ls", remote ? L"远端" : L"本机", remote ? label : L"Windows");
    text(line[1], demo ? L"隔离试用" : L"按键转发待验");
    text(line[3], headline);
    swprintf(headline, 630, L"可切到　%ls", label);
    text(line[13], ready && !remote ? headline : L"");
    text(line[4], reason == 0 && remote ? L"只在远控窗口聚焦时生效" : reasons[reason >= 0 && reason <= 10 ? reason : 3]);
    if (!testing) {
        // 低级钩子在系统更新切换态之前触发，回到 UI 循环再读本机实际状态。
        int caps = GetKeyState(VK_CAPITAL) & 1;
        if (localCaps != caps) { localCaps = caps; text(line[12], caps ? L"开启" : L"关闭"); }
    }
    BOOL ended = reason == 3 || reason == 4 || reason == 9 || reason == 10;
    EnableWindow(change, !ended && (!isolated || demo));
    if (isolated && !!(GetWindowLongPtrW(change, GWL_STYLE) & WS_VISIBLE) != !!demo)
        ShowWindow(change, demo ? SW_SHOWNA : SW_HIDE);
    text(change, demo ? (remote ? L"模拟回到本机" : L"模拟切到远端 Mac") :
         ended ? L"请退出后重新打开" : !ready ? L"重新确认，保持本机" : remote ? L"Control    回到本机" : L"Control    切到远端 Mac");
    if (sample) text(sample, demo ? L"结束隔离试用" : L"开始隔离试用");
    const wchar_t *tip = demo ? L"UUFlow    隔离试用" :
                         remote ? L"UUFlow    远端" : L"UUFlow    本机";
    if (!testing && wcscmp(icon.szTip, tip)) {
        wcscpy_s(icon.szTip, 128, tip);
        Shell_NotifyIconW(NIM_MODIFY, &icon);
    }
}

static void refresh(void) {
    if (active) {
        HWND front = GetForegroundWindow();
        DWORD pid = 0;
        BOOL matched = match(front, &pid);
        DWORD owner = 0;
        // 失焦允许回到原控件，原控件或进程消失则结束这一轮。禁止同名新窗口接手。
        if (focusWindow && (!GetWindowThreadProcessId(focusWindow, &owner) || owner != focusPid ||
                            GetAncestor(focusWindow, GA_ROOT) != focusRoot ||
                            (matched && (front != focusRoot || pid != focusPid)))) {
            if (dispatch(UF_DISCONNECTED, 0, 0)) stopHooks();
        }
        if (target && (!matched || front != target || pid != targetPid)) lose();
        if (active && matched && !target) { target = front; targetPid = pid; }
    }
    if (dispatch(UF_REFRESH, 0, 0) && active) stopHooks();
    if (closing && !active) PostQuitMessage(0);
}
static void show(void) {
    if (IsWindowVisible(panel)) { ShowWindow(panel, SW_HIDE); return; }
    POINT p;
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!GetCursorPos(&p) || !GetMonitorInfoW(MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST), &info)) return;
    RECT r = info.rcWork;
    int x = max(r.left, min(p.x - px(172), r.right - px(344)));
    int y = max(r.top, min(p.y - px(438), r.bottom - px(430)));
    refresh();
    SetWindowPos(panel, HWND_TOPMOST, x, y, px(344), px(430), SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

static LRESULT CALLBACK procedure(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
    if (recreate && msg == recreate && !testing && icon.hWnd) {
        if (!Shell_NotifyIconW(NIM_ADD, &icon)) PostQuitMessage(12);
        return 0;
    }
    switch (msg) {
    case WM_TIMER: refresh(); return 0;
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case TRAY:
        if (!closing && (lp == WM_LBUTTONUP || lp == WM_RBUTTONUP)) show();
        return 0;
    case WM_COMMAND:
        if (HIWORD(wp) != BN_CLICKED) break;
        if (LOWORD(wp) == QUIT) {
            closing = TRUE;
            dispatch(UF_QUIT, 0, 0);
            ShowWindow(panel, SW_HIDE);
            refresh();
            return 0;
        }
        if (LOWORD(wp) == SAMPLE && sample) dispatch(UF_SAMPLE, 0, 0);
        if (LOWORD(wp) == CHANGE && IsWindowEnabled(change)) dispatch(UF_CHOICE, 0, 0);
        return 0;
    case WM_CTLCOLORSTATIC:
        SetTextColor((HDC)wp, ink);
        SetBkColor((HDC)wp, paper);
        return (LRESULT)background;
    case WM_ERASEBKGND: return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(w, &ps);
        if (background) FillRect(dc, &ps.rcPaint, background);
        if (icon.hIcon) DrawIconEx(dc, px(16), px(11), icon.hIcon, px(22), px(22), 0, NULL, DI_NORMAL);
        HBRUSH rule = CreateSolidBrush(dark ? RGB(65,65,65) : RGB(223,223,223));
        int rows[] = {46,152,195,238,281,324,381};
        for (int i=0; i<7; i++) {
            RECT bar = {px(12), px(rows[i]), px(332), px(rows[i])+1};
            FillRect(dc, &bar, rule);
        }
        DeleteObject(rule);
        EndPaint(w, &ps);
        return 0;
    }
    case WM_CLOSE: ShowWindow(w, SW_HIDE); return 0;
    }
    return DefWindowProcW(w, msg, wp, lp);
}

static BOOL exercise(void) {
    // 不挂钩子，不注册托盘，不创建真实会话。走原生窗口消息及控制器回调。
    wchar_t result[256];
    int commands[] = { SAMPLE, CHANGE, CHANGE, SAMPLE };
    for (int i=0; i<4; i++) {
        SendMessageW(panel, WM_COMMAND, commands[i], 0);
        if (!GetWindowTextW(line[3], result, 256) || wcsncmp(result, i == 1 ? L"远端" : L"本机", 2)) return FALSE;
        GetWindowTextW(line[13], result, 256);
        if (wcscmp(result, i == 0 || i == 2 ? L"可切到　书桌 Mac" : L"")) return FALSE;
        if (i != 3 && (!GetWindowTextW(change, result, 256) || wcsncmp(result, L"模拟", 2))) return FALSE;
        if (!!IsWindowEnabled(change) != (i != 3)) return FALSE;
    }
    if (!GetWindowTextW(line[10], result, 256) || wcscmp(result, L"待确认")) return FALSE;
    char name[201];
    for (int i=0; i<200; ++i) name[i] = i == 199 ? 'Z' : 'A';
    name[200] = 0;
    for (int i=0; i<2; ++i) {
        uf_display(1, i, 0, name, 0);
        HWND field = line[i ? 3 : 13];
        wchar_t expected[256] = {0};
        if (GetWindowTextW(field, expected, 256) < 200 || expected[wcslen(expected)-1] != L'Z') return FALSE;
        result[0] = 0;
        TTTOOLINFOW tool = nameTip(field, result);
        SendMessageW(tips, TTM_GETTEXTW, 256, (LPARAM)&tool);
        if (wcscmp(expected, result)) return FALSE;
    }
    uf_display(0, 0, 0, "", 10);
    if (IsWindowEnabled(change) || GetWindowTextLengthW(line[13])) return FALSE;
    return !active && !keyboard && !pointer && !foreground;
}

int32_t uf_run(UFHandler callback, const char *window, const char *executable, const char *expectedClass, int32_t test) {
    dispatch = callback;
    testing = test != 0;
    isolated = testing || !*window || !*executable;
    HINSTANCE instance = GetModuleHandleW(NULL);
    HANDLE singleton = testing ? NULL : CreateMutexW(NULL, FALSE, L"Local\\UUFlowControllerTray");
    if (!testing && (!singleton || GetLastError() == ERROR_ALREADY_EXISTS)) return 3;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    scale = (int)GetDpiForSystem();
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = procedure;
    wc.hInstance = instance;
    wc.lpszClassName = L"UUFlowControllerTray";
    wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    if (!RegisterClassW(&wc)) return 4;
    panel = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, wc.lpszClassName,
                            L"UUFlow", WS_POPUP | WS_CLIPCHILDREN, 0,0,px(344),px(430),
                            NULL, NULL, instance, NULL);
    if (!panel || !setup()) return 5;
    wchar_t file[1024];
    DWORD length = GetModuleFileNameW(NULL, file, 1024);
    if (!length || length >= 1024 || !wcsrchr(file, L'\\')) return 7;
    *(wcsrchr(file, L'\\') + 1) = 0;
    if (wcscat_s(file, 1024, L"Controller.ico")) return 7;
    icon.cbSize = sizeof(icon);
    icon.hWnd = panel;
    icon.uID = 1;
    icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    icon.uCallbackMessage = TRAY;
    icon.hIcon = (HICON)LoadImageW(NULL, file, IMAGE_ICON, 0, 0, LR_LOADFROMFILE | LR_DEFAULTSIZE);
    wcscpy_s(icon.szTip, 128, L"UUFlow");
    if (!icon.hIcon) return 8;
    if (testing) {
        refresh();
        BOOL ok = exercise();
        DestroyIcon(icon.hIcon);
        DestroyWindow(panel);
        return ok ? 0 : 6;
    }
    if (!Shell_NotifyIconW(NIM_ADD, &icon)) return 8;
    recreate = RegisterWindowMessageW(L"TaskbarCreated");
    if (!isolated) {
        if (decode(expectedClass, focusClass, 256) && configure(window, executable)) {
            foreground = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, NULL,
                                          focusChanged, 0, 0, WINEVENT_OUTOFCONTEXT);
            pointer = SetWindowsHookExW(WH_MOUSE_LL, onMouse, instance, 0);
            keyboard = SetWindowsHookExW(WH_KEYBOARD_LL, onKey, instance, 0);
            active = foreground && pointer && keyboard;
        }
        if (!active) { stopHooks(); dispatch(UF_ERROR, 0, 0); }
    }
    refresh();
    if (!SetTimer(panel, 1, 125, NULL)) PostQuitMessage(9);
    MSG message;
    int status;
    while ((status = GetMessageW(&message, NULL, 0, 0)) > 0) {
        if (!IsDialogMessageW(panel, &message)) { TranslateMessage(&message); DispatchMessageW(&message); }
    }
    KillTimer(panel, 1);
    stopHooks();
    Shell_NotifyIconW(NIM_DELETE, &icon);
    DestroyIcon(icon.hIcon);
    DestroyWindow(panel);
    DeleteObject(background);
    DeleteObject(normal);
    DeleteObject(bold);
    DeleteObject(large);
    CloseHandle(singleton);
    return status == -1 ? 10 : (int32_t)message.wParam;
}
