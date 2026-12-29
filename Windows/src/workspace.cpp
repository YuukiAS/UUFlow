#include "workspace.hpp"
#ifdef _WIN32
#include <windows.h>
#include <cwchar>
#endif

namespace uu {
struct Workspace::Native {
#ifdef _WIN32
    HWND root{}, edits[2]{};
    HKL layout{};
    RECT original[2]{};
    const wchar_t* drafts[2]{L"draft one", L"draft two"};

    ~Native() { if (root) DestroyWindow(root); }

    bool owns(int index) const {
        DWORD process = 0;
        HWND edit = edits[index];
        return edit && GetWindowThreadProcessId(edit, &process) == GetCurrentThreadId() &&
            process == GetCurrentProcessId() && GetParent(edit) == root &&
            GetWindowLongPtrW(edit, GWLP_USERDATA) == reinterpret_cast<LONG_PTR>(this);
    }

    bool setup() {
        root = CreateWindowExW(WS_EX_NOACTIVATE, L"STATIC", L"", WS_POPUP,
            canvas.x, canvas.y, canvas.width, canvas.height, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!root || IsWindowVisible(root)) return false;
        layout = GetKeyboardLayout(0);
        if (!layout || !MapVirtualKeyExW('A', MAPVK_VK_TO_VSC, layout)) return false;
        for (int i = 0; i < 2; ++i) {
            HWND edit = CreateWindowExW(0, L"EDIT", drafts[i], WS_CHILD | ES_MULTILINE | (i ? 0 : WS_VISIBLE),
                i * 120, i * 50, 510, 320, root, nullptr, GetModuleHandleW(nullptr), nullptr);
            if (!edit) return false;
            edits[i] = edit;
            SetWindowLongPtrW(edit, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
            if (!owns(i) || !GetWindowRect(edit, &original[i])) return false;
            SendMessageW(edit, EM_SETSEL, 1, 5);
        }
        return verify(0);
    }

    bool verify(int selected) const {
        if (IsWindowVisible(root) || GetKeyboardLayout(0) != layout) return false;
        for (int i = 0; i < 2; ++i) {
            if (!owns(i)) return false;
            HWND edit = edits[i];
            wchar_t text[32]{};
            if (!GetWindowTextW(edit, text, 32) || std::wcscmp(text, drafts[i]) ||
                SendMessageW(edit, EM_GETSEL, 0, 0) != MAKELONG(1, 5) ||
                bool(GetWindowLongPtrW(edit, GWL_STYLE) & WS_VISIBLE) != (i == selected)) return false;
        }
        return true;
    }

    bool restored() const {
        if (!verify(0)) return false;
        for (int i = 0; i < 2; ++i) {
            RECT actual{};
            if (!GetWindowRect(edits[i], &actual) || !EqualRect(&actual, &original[i])) return false;
        }
        return true;
    }

    bool apply(int selected, const Area* area) {
        if (area) {
            RECT box{};
            if (!GetClientRect(root, &box) || box.right != canvas.width || box.bottom != canvas.height) return false;
        }
        for (int i = 0; i < 2; ++i) {
            if (!owns(i)) return false;
            RECT r = original[i];
            POINT pt{r.left, r.top};
            if (!ScreenToClient(root, &pt)) return false;
            if (area) {
                pt = {area->x, area->y};
                POINT origin = pt;
                if (!ClientToScreen(root, &origin)) return false;
                r = {origin.x, origin.y, origin.x + area->width, origin.y + area->height};
            }
            RECT actual{};
            if (!SetWindowPos(edits[i], nullptr, pt.x, pt.y, r.right - r.left, r.bottom - r.top,
                              SWP_NOACTIVATE | SWP_NOZORDER | (i == selected ? SWP_SHOWWINDOW : SWP_HIDEWINDOW)) ||
                !GetWindowRect(edits[i], &actual) || !EqualRect(&actual, &r)) return false;
        }
        return verify(selected);
    }
#else
    // 非 Windows 构建只核验同一管道协议、选择顺序和几何运算。
    bool setup() { return true; }
    bool restored() const { return true; }
    bool apply(int, const Area* area) {
        return !area || (area->x >= 0 && area->y >= 0 && area->width > 0 && area->height > 0 &&
            area->width + area->x <= canvas.width && area->height + area->y <= canvas.height);
    }
#endif
};

Workspace::Workspace() = default;
Workspace::~Workspace() = default;

bool Workspace::open(int width, int height) {
    if (native) return false;
    auto fitted = fit(canvas, width, height);
    if (!fitted) return false;
    auto candidate = std::make_unique<Native>();
    if (!candidate->setup()) return false;
    content = *fitted;
    native = std::move(candidate);
    return true;
}

bool Workspace::toggle() {
    if (!native || !native->apply(1 - selected, &content)) return false;
    selected = 1 - selected;
    return true;
}

bool Workspace::restore() {
    if (!native || !native->apply(0, nullptr)) return false;
    selected = 0;
    return true;
}

bool Workspace::restored() const {
    return native && selected == 0 && native->restored();
}
}
