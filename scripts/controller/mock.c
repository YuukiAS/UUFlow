// 只检查 Swift 到 C 的消息边界。Win32 窗口与钩子须在 Windows 验收。
#include "WindowsTray.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
static int ready, remote, demo;
int32_t uf_focused(void) { abort(); }
int32_t uf_down(int32_t vk) { abort(); }
int32_t uf_send(int32_t a, int32_t b) { abort(); }
const char *uf_cli(void) { abort(); }
void uf_display(int32_t r, int32_t d, int32_t s, const char *label, int32_t why) {
    ready = r;
    remote = d;
    demo = s;
    assert(!!*label == d);
}
int32_t uf_run(UFHandler callback, const char *title, const char *exe, const char *focus, int32_t test) {
    assert(test && !*title && !*exe);
    callback(UF_REFRESH, 0, 0);
    assert(!ready && !remote);
    callback(UF_CHOICE, 0, 0);
    assert(!ready && !remote);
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
