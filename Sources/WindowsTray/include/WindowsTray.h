#ifndef UUFLOW_TRAY_H
#define UUFLOW_TRAY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 回调仅在拥有托盘和低级事件钩子的 UI 线程上调用。
typedef int32_t (*UFHandler)(int32_t kind, int32_t key, int32_t flags);
enum { UF_REFRESH=0, UF_KEY=1, UF_BLUR=2, UF_CHOICE=3, UF_SAMPLE=4, UF_MOUSE=5, UF_ERROR=6, UF_PRESS=7, UF_RELEASE=8, UF_QUIT=9, UF_DISCONNECTED=10 };
int32_t uf_run(UFHandler callback, const char *title, const char *executable, const char *focusClass, int32_t test);
int32_t uf_focused(void);
int32_t uf_injected(void);
int32_t uf_down(int32_t vk);
int32_t uf_send(const int32_t *frame, int32_t count);
uint64_t uf_clock(void);
int32_t uf_send_until(const int32_t *frame, int32_t count, uint64_t deadline);
const char *uf_cli(void);
void uf_display(int32_t ready, int32_t remote, int32_t sample, const char *name, int32_t reason);
#ifdef __cplusplus
}
#endif
#endif
