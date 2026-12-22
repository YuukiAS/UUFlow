"""在构建目录内统一记录原生命令的标准流和退出码，防止空测试通过。"""
import json
from pathlib import Path
import re
import subprocess
import sys


def require_target(triple):
    if triple != "x86_64-unknown-windows-msvc":
        raise ValueError("Windows x64 MSVC required, got " + triple)


def require_tests(output, expected):
    plain = re.sub(r"\x1b\[[0-9;]*m", "", output)
    found = re.findall(r"Test run with (\d+) tests?(?: in \d+ suites?)? passed\b", plain)
    if expected <= 0 or found != [str(expected)]:
        raise ValueError(f"Swift Testing: expected {expected} tests, got {found}")


def run(log, args, *, json_only=False):
    label = " ".join([Path(args[0]).name, *args[1:]])
    print("run=" + label, file=log, flush=True)
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE if json_only else subprocess.STDOUT)
    text = result.stdout.decode("utf-8", errors="replace")
    if result.stderr:
        warning = result.stderr.decode("utf-8", errors="replace")
        print(warning, file=log)
        print(warning, file=sys.stderr)
    print(text, file=log)
    print(f"exit={result.returncode}", file=log, flush=True)
    print(text, flush=True)
    result.check_returncode()
    return text


if __name__ == "__main__":
    _, path, swift, suite, simulation = sys.argv
    sys.stdout.reconfigure(errors="replace")
    with Path(path).open("a", encoding="utf-8") as log:
        try:
            run(log, [swift, "--version"])
            target = run(log, [swift, "-print-target-info"], json_only=True)
            require_target(json.loads(target)["target"]["triple"])
            count = sum(len(re.findall(r"^\s*@Test\b", file.read_text(encoding="utf-8"), re.M))
                        for file in Path("Tests", suite).glob("*.swift"))
            require_tests(run(log, [swift, "test", "--filter", suite]), count)
            run(log, [sys.executable, "-IB", simulation])
            run(log, [swift, "build", "-c", "release", "--product", "UUFlowTray"])
        except Exception as error:
            print("failed=" + str(error), file=log)
            raise
