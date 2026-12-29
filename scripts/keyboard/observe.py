"""短时只读核对发布请求与助手回报。仅输出固定代号，不记录设备原名或输入内容。"""
import importlib.util
import json
from pathlib import Path
import sys
import time


EXPECTED = {"pc": "windows", "tablet": "off", "phone": "off"}


def read_state(auto):
    with auto.UUFLOW.open("rb") as stream:
        raw = stream.read(8193)
    if len(raw) > 8192:
        raise ValueError("oversize")
    return json.loads(raw, object_pairs_hook=auto.strict_object)


def sample(auto, aliases, boot, now):
    """返回确认的设备代号或未确认原因。时间戳只在内存中用来去重。"""
    try:
        # 助手本身按启动身份、策略时间、请求时间和有效期匹配。跨文件读取时防止换手。
        state = read_state(auto)
        selection = auto.resolve_selection(boot, now)
        if selection.get("source") != "uuflow":
            return "manual", None
        if selection["reason"] not in ("active", "ended"):
            return "unconfirmed", None
        report = auto.current_report(selection)
        if (not report or type(report.get("uuflow_schema")) is not int
                or report["uuflow_schema"] != 2 or not report["applied"]
                or report.get("reason") != "applied"):
            return "pending", None
        stamp = selection["updated_at"]
        active = selection["reason"] == "active"
        if (not isinstance(state, dict) or state.get("changed_at") != stamp
                or state.get("schema_version") != 2 or not state.get("request_id")
                or type(state.get("request_order")) is not int
                or state.get("request_id") != report.get("request_id")
                or state.get("request_order") != selection.get("request_order")
                or state.get("episode_active") is not active or state.get("held") is not False
                or state.get("effective_mode") != selection["mode"]
                or state != read_state(auto) or selection != auto.resolve_selection(boot, now)):
            return "changing", None
        if stamp < auto.boot_time():
            return "unconfirmed", None
        if not active and state.get("controller_name") is None:
            return "ended", state["request_order"]
        if not active or not isinstance(state.get("controller_name"), str):
            return "unexpected", None
        alias = aliases.get(state["controller_name"])
        if alias not in EXPECTED or EXPECTED[alias] != selection["mode"]:
            return "unexpected", None
        return alias, state["request_order"]
    except (OSError, ValueError, KeyError, RecursionError):
        return "unavailable", None


def main(checkout, names):
    path = Path(checkout) / "macos/karabiner/uu-session/auto.py"
    spec = importlib.util.spec_from_file_location("keeper", path)
    auto = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(auto)
    devices = json.loads(Path(names).read_bytes(), object_pairs_hook=auto.strict_object)
    if (not isinstance(devices, dict) or set(devices) != set(EXPECTED)
            or not all(isinstance(n, str) and n.strip() for n in devices.values())
            or len(set(devices.values())) != len(devices)):
        raise ValueError("invalid device map")
    aliases = {name: key for key, name in devices.items()}
    watch(auto, aliases, auto.boot_identity())


def watch(auto, aliases, boot):
    start = time.monotonic()
    previous = None
    newest = 0
    request = 0
    while time.monotonic() - start < 1800:
        result = sample(auto, aliases, boot, time.time())
        if previous != result:
            kind, stamp = result
            if stamp is not None and stamp > newest:
                newest = stamp
                request += 1
            elif stamp is not None and stamp < newest:
                kind, stamp = "out_of_order", None
            print(json.dumps({"elapsed_ms": round((time.monotonic() - start) * 1000),
                              "observation": kind, "request": request if stamp else None}), flush=True)
            previous = result
        time.sleep(0.5)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except KeyboardInterrupt:
        sys.exit(130)
