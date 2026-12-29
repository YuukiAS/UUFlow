// 单独启动的只读观察器。没有键盘钩子、动作注入、轨迹落盘或系统手势设置写入。
#include <windows.h>
extern "C" {
#include <hidsdi.h>
}
#include <cstddef>
#include <cstdio>
#include <cstring>
#include "touchpad.hpp"

namespace {
using namespace touchpad;
constexpr USAGE digitizer = 0x0d, pad = 5;
struct Finger {
    USHORT link;
    HIDP_VALUE_CAPS x, y;
};

struct Device {
    HANDLE handle;
    alignas(16) BYTE descriptor[65536];
    HIDP_CAPS caps;
    Finger fingers[5];
    unsigned slots, capacity, remaining;
    UCHAR input;
    Gesture gesture;
    bool ready;
    ULONGLONG inspected;
    PHIDP_PREPARSED_DATA data() { return reinterpret_cast<PHIDP_PREPARSED_DATA>(descriptor); }

    bool value(USAGE page, USHORT link, USAGE usage, HIDP_VALUE_CAPS& cap) {
        USHORT count = 1;
        return HidP_GetSpecificValueCaps(HidP_Input, page, link, usage, &cap, &count, data()) == HIDP_STATUS_SUCCESS
            && count == 1 && cap.ReportID == input && cap.ReportCount == 1 && cap.BitSize <= 32;
    }

    bool button(USHORT link, USAGE usage) {
        USHORT count = 1;
        HIDP_BUTTON_CAPS b{};
        return HidP_GetSpecificButtonCaps(HidP_Input, digitizer, link, usage, &b, &count, data()) == HIDP_STATUS_SUCCESS
            && count == 1 && b.ReportID == input;
    }

    bool readLimit() {
        HIDP_VALUE_CAPS feature{};
        USHORT length = 1;
        char bytes[1024]{};
        if (!caps.FeatureReportByteLength || caps.FeatureReportByteLength > sizeof(bytes) ||
            HidP_GetSpecificValueCaps(HidP_Feature, digitizer, 0, 0x55, &feature, &length, data()) != HIDP_STATUS_SUCCESS ||
            length != 1) return false;
        wchar_t path[2048]{};
        UINT size = 2048;
        if (GetRawInputDeviceInfoW(handle, RIDI_DEVICENAME, path, &size) == UINT(-1) || !size || size >= 2048) return false;
        HANDLE native = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
        if (native == INVALID_HANDLE_VALUE) return false;
        bytes[0] = static_cast<char>(feature.ReportID);
        bool ok = HidD_GetFeature(native, bytes, caps.FeatureReportByteLength) != FALSE;
        CloseHandle(native);
        ULONG limit = 0;
        if (!ok || HidP_GetUsageValue(HidP_Feature, digitizer, feature.LinkCollection, 0x55, &limit, data(),
                                      bytes, caps.FeatureReportByteLength) != HIDP_STATUS_SUCCESS) return false;
        capacity = limit;
        return capacity >= 4 && capacity <= 5;
    }

    bool inspect() {
        UINT bytes = sizeof(descriptor);
        auto got = GetRawInputDeviceInfoW(handle, RIDI_PREPARSEDDATA, descriptor, &bytes);
        if (!got || got == UINT(-1) || got > sizeof(descriptor) || HidP_GetCaps(data(), &caps) != HIDP_STATUS_SUCCESS
            || caps.UsagePage != digitizer || caps.Usage != pad || !caps.InputReportByteLength) return false;
        HIDP_VALUE_CAPS c{};
        USHORT count = 1;
        if (HidP_GetSpecificValueCaps(HidP_Input, digitizer, 0, 0x54, &c, &count, data()) != HIDP_STATUS_SUCCESS ||
            count != 1 || !readLimit()) return false;
        input = c.ReportID;
        if (!value(digitizer, 0, 0x56, c) || c.BitSize != 16) return false;
        HIDP_LINK_COLLECTION_NODE nodes[128]{};
        ULONG length = 128;
        if (HidP_GetLinkCollectionNodes(nodes, &length, data()) != HIDP_STATUS_SUCCESS || length > 128) return false;
        for (USHORT i = 1; i < length; ++i) {
            if (nodes[i].LinkUsagePage != digitizer || nodes[i].LinkUsage != 0x22) continue;
            if (slots == 5) return false;
            auto& f = fingers[slots++];
            f.link = i;
            if (!button(i, 0x42) || !button(i, 0x47) || !value(digitizer, i, 0x51, c)
                || !value(1, i, 0x30, f.x) || !value(1, i, 0x31, f.y)) return false;
        }
        return slots > 0 && slots <= capacity;
    }

    bool decode(char* packet, unsigned length, Report& r) {
        if (length != caps.InputReportByteLength || static_cast<UCHAR>(packet[0]) != input) return false;
        auto read = [&](USAGE page, USHORT link, USAGE usage, unsigned& out) {
            ULONG n = 0;
            if (HidP_GetUsageValue(HidP_Input, page, link, usage, &n, data(), packet, length) != HIDP_STATUS_SUCCESS) return false;
            out = n;
            return true;
        };
        if (!read(digitizer, 0, 0x54, r.total) || !read(digitizer, 0, 0x56, r.scan) || r.total > capacity) return false;
        if (r.total) remaining = r.total;
        if (!remaining) return false;
        r.used = remaining < slots ? remaining : slots;
        remaining -= r.used;
        for (unsigned i = 0; i < r.used; ++i) {
            auto& f = fingers[i];
            auto& c = r.contacts[i];
            auto axis = [&](USAGE which, HIDP_VALUE_CAPS& scale, int& target) {
                unsigned raw = 0;
                if (!read(1, f.link, which, raw) || scale.LogicalMin < 0 || scale.LogicalMax <= scale.LogicalMin ||
                    raw < static_cast<unsigned>(scale.LogicalMin) || raw > static_cast<unsigned>(scale.LogicalMax)) return false;
                target = static_cast<int>((raw - scale.LogicalMin) * 10000ULL / (scale.LogicalMax - scale.LogicalMin));
                return true;
            };
            if (!read(digitizer, f.link, 0x51, c.id) || !axis(0x30, f.x, c.x) || !axis(0x31, f.y, c.y)) return false;
            USAGE buttons[12]{};
            ULONG count = 12;
            if (HidP_GetUsages(HidP_Input, digitizer, f.link, buttons, &count, data(), packet, length) != HIDP_STATUS_SUCCESS ||
                count > 12) return false;
            for (ULONG j = 0; j < count; ++j) {
                if (buttons[j] == 0x42) c.tip = true;
                if (buttons[j] == 0x47) c.confidence = true;
            }
        }
        return true;
    }
};

Device padState{};
unsigned counts[5]{}, unsupported, reports, frames, four, invalid;
HWND foreground{};
void reset(unsigned reported = 0) {
    padState.gesture.interrupt(invalid, reported);
    padState.remaining = 0;
}

void sample(HRAWINPUT input) {
    alignas(RAWINPUT) BYTE buffer[16384];
    UINT length = sizeof(buffer);
    const UINT received = GetRawInputData(input, RID_INPUT, buffer, &length, sizeof(RAWINPUTHEADER));
    constexpr auto header = offsetof(RAWINPUT, data) + offsetof(RAWHID, bRawData);
    if (received == UINT(-1) || received < header || received > sizeof(buffer)) { ++invalid; reset(); return; }
    auto raw = reinterpret_cast<RAWINPUT*>(buffer);
    HANDLE source = raw->header.hDevice;
    if (!source || raw->header.dwType != RIM_TYPEHID || raw->header.dwSize != received) { ++unsupported; reset(); return; }
    auto& hid = raw->data.hid;
    if (!hid.dwSizeHid || !hid.dwCount || hid.dwCount > (received - header) / hid.dwSizeHid) { ++invalid; reset(); return; }
    if (source != padState.handle || (!padState.ready && GetTickCount64() - padState.inspected >= 2000)) {
        reset();
        padState = {};
        padState.handle = source;
        padState.ready = padState.inspect();
        padState.inspected = GetTickCount64();
        std::printf("precision=%s capacity=%u slots=%u\n", padState.ready ? "readable" : "unknown",
                    padState.capacity, padState.slots);
    }
    if (!padState.ready) { ++unsupported; return; }
    HWND window = GetForegroundWindow();
    if (window != foreground) reset();
    foreground = window;
    for (DWORD i = 0; i < hid.dwCount; ++i) {
        Report p{};
        auto packet = reinterpret_cast<char*>(hid.bRawData + i * hid.dwSizeHid);
        if (!padState.decode(packet, hid.dwSizeHid, p)) { reset(p.total); ++invalid; continue; }
        if (p.total && padState.gesture.pending()) padState.gesture.interrupt(invalid);
        ++reports;
        if (p.total >= 4) ++four;
        auto dir = padState.gesture.read(p, reinterpret_cast<std::uintptr_t>(source),
                    reinterpret_cast<std::uintptr_t>(window), GetTickCount64(), padState.capacity);
        if (padState.gesture.accepted) ++frames;
        else if (!padState.gesture.pending()) ++invalid;
        if (dir != Direction::none && window == GetForegroundWindow()) ++counts[static_cast<unsigned>(dir)];
    }
}

// 某些驱动的同步 Feature 读取可能一直不返回。只在本独立进程设置硬期限。
DWORD WINAPI deadline(void*) {
    Sleep(32000);
    ExitProcess(10);
}

LRESULT CALLBACK procedure(HWND window, UINT message, WPARAM w, LPARAM l) {
    if (message == WM_INPUT) sample(reinterpret_cast<HRAWINPUT>(l));
    if (message == WM_INPUT_DEVICE_CHANGE && reinterpret_cast<HANDLE>(l) == padState.handle) { reset(); padState = {}; }
    if (message == WM_TIMER && GetForegroundWindow() != foreground) reset();
    return DefWindowProcW(window, message, w, l);
}
}

int main(int argc, char** argv) {
    if (argc != 2 || std::strcmp(argv[1], "--observe-30s")) return 2;
    auto watchdog = CreateThread(nullptr, 0, deadline, nullptr, 0, nullptr);
    if (!watchdog) return 11;
    CloseHandle(watchdog);
    WNDCLASSW cls{};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpfnWndProc = procedure;
    cls.lpszClassName = L"UUFlowTouchpadObservation";
    if (!RegisterClassW(&cls)) return 3;
    auto window = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, cls.hInstance, nullptr);
    if (!window) return 4;
    RAWINPUTDEVICE device{digitizer, pad, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, window};
    if (!RegisterRawInputDevices(&device, 1, sizeof(device))) { DestroyWindow(window); return 5; }
    auto timer = SetTimer(window, 1, 80, nullptr);
    auto start = GetTickCount64();
    MSG msg{};
    int status = timer ? 0 : 6;
    while (!status && GetTickCount64() - start < 30000) {
        int result = GetMessageW(&msg, nullptr, 0, 0);
        if (result <= 0) { status = 7; break; }
        DispatchMessageW(&msg);
    }
    reset();
    if (timer) KillTimer(window, timer);
    device = {digitizer, pad, RIDEV_REMOVE, nullptr};
    if (!RegisterRawInputDevices(&device, 1, sizeof(device))) status = 8;
    DestroyWindow(window);
    std::printf("reports=%u frames=%u unknown=%u invalid=%u four_or_more=%u left=%u right=%u up=%u down=%u sent=0\n",
                reports, frames, unsupported, invalid, four, counts[1], counts[2], counts[3], counts[4]);
    if (status) return status;
    return frames ? 0 : 9;
}
