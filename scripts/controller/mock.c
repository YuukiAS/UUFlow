// 只检查 Swift 到 C 的消息边界。Win32 窗口与钩子须在 Windows 验收。
#include "WindowsTray.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int ready, remote, demo, reason;
int32_t uf_focused(void) { abort(); }
int32_t uf_injected(void) { abort(); }
int32_t uf_down(int32_t vk) { abort(); }
int32_t uf_send(const int32_t *frame, int32_t count) { abort(); }
int32_t uf_send_until(const int32_t *frame, int32_t count, uint64_t deadline) { abort(); }
uint64_t uf_clock(void) { abort(); }
const char *uf_cli(void) { abort(); }
void uf_display(int32_t r, int32_t d, int32_t s, const char *label, int32_t why) {
    ready = r;
    remote = d;
    demo = s;
    reason = why;
    assert(!!*label == r);
}
int32_t uf_run(UFHandler callback, const char *title, const char *exe, const char *focus, int32_t test) {
    if (getenv("UF_EXPECT_PILOT")) {
        if (test || strcmp(title, "A") || strcmp(exe, "example") || strcmp(focus, "Example")) return 20;
        callback(UF_ERROR, 0, 0);
        if (callback(UF_REFRESH, 0, 0) != 1 || reason != 3 || ready || remote) return 21;
        callback(UF_CHOICE, 0, 0);
        if (reason != 3 || remote || ready || demo) return 22;
        puts("pilot parameters and terminal failure passed");
        return 0;
    }
    if (*title || *exe || *focus) return 20;
    if (!test) puts("ordinary launch isolated");
    callback(UF_REFRESH, 0, 0);
    assert(!ready && !remote);
    callback(UF_CHOICE, 0, 0);
    assert(!ready && !remote && reason == 2);
    callback(UF_PRESS, 0, 0);
    callback(UF_SAMPLE, 0, 0);
    callback(UF_REFRESH, 0, 0);
    callback(UF_CHOICE, 0, 0);
    callback(UF_RELEASE, 0, 0);
    assert(ready && demo && !remote);
    callback(UF_CHOICE, 0, 0);
    assert(ready && demo && remote);
    callback(UF_CHOICE, 0, 0);
    assert(ready && demo && !remote);
    callback(UF_SAMPLE, 0, 0);
    assert(!ready && !demo && !remote);
    puts("Swift/C isolated callbacks: 6 checks plus stale press passed");
    return 0;
}
