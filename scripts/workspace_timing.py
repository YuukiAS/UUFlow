"""从标准输入提取本机计时。每次连接一行，不转存原日志。"""
import json
import re
import sys

STAGES = ("连接", "取得控制端", "开始记录窗口位置", "窗口位置已记录", "本机面板可见", "串流屏幕匹配", "虚拟屏上线", "虚拟屏出现",
          "开始还原其他窗口", "其他窗口已核对", "准备期间已选", "开始执行选择",
          "屏幕布局已恢复", "系统枚举到屏幕", "首页面板已显示", "首页控件已启用",
          "首个窗口已确认", "首个窗口可选", "首次选择窗口", "首个窗口已置前", "目录完成")
MARK = re.compile(r"\[[0-9.: -]{4,32}\] \[info\] 工作区 ([^ ]+) \+([0-9]{1,12}) ms")


INTERVALS = {
    "host_pick_ready": ("连接", "首个窗口可选"),
    "recognition": ("连接", "取得控制端"),
    "identified_to_online": ("取得控制端", "虚拟屏上线"),
    "local_panel_to_stream": ("本机面板可见", "串流屏幕匹配"),
    "online_to_panel": ("虚拟屏上线", "首页面板已显示"),
    "restore_other_windows": ("开始还原其他窗口", "其他窗口已核对"),
    "first_selection_to_first_execution": ("首次选择窗口", "开始执行选择"),
    "snapshot": ("开始记录窗口位置", "窗口位置已记录"),
    "display_to_panel": ("虚拟屏出现", "首页面板已显示"),
    "panel_to_enabled": ("首页面板已显示", "首页控件已启用"),
    "confirmed_to_selectable": ("首个窗口已确认", "首个窗口可选"),
    # 两个首次事件可能来自不同的操作，不能推断单次点击的耗时。
    "first_selection_to_first_front": ("首次选择窗口", "首个窗口已置前"),
}


def lines(stream):
    try:
        yield from stream
    except KeyboardInterrupt:
        # 操作员结束跟随时也要交出最后一段不完整的采样。
        return


def sessions(stream):
    times = {}

    def result():
        delta = {k: times[b] - times[a] for k, (a, b) in INTERVALS.items()
                 if a in times and b in times and times[b] >= times[a]}
        return {"host_ms": times, "interval_ms": delta, "missing": [x for x in STAGES if x not in times]}

    for line in lines(stream):
        match = MARK.fullmatch(line.rstrip("\r\n"))
        if not match or match[1] not in STAGES:
            continue
        if match[1] == "连接" and match[2] == "0":
            if times:
                yield result()
            times = {}
        elif not times:
            continue
        times.setdefault(match[1], int(match[2]))
    if times:
        yield result()


if __name__ == "__main__":
    try:
        for row in sessions(sys.stdin):
            print(json.dumps(row, ensure_ascii=False), flush=True)
    except KeyboardInterrupt:
        sys.exit(130)
