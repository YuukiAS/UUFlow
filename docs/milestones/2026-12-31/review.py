"""只核对送审材料、候选和外部回执是否匹配。不执行包内代码，不签发判决。"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import sys
import zipfile

CASES = {"M1": "K1 K2 K3 T1 T2 R1", "M2": "P1 P2 P3 P4 R2",
         "M3": "C1 C2", "M4": "W1 W2", "M5": "Z1 Z2"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def parse(data):
    def unique(pairs):
        require(len(dict(pairs)) == len(pairs), "JSON 键重复")
        return dict(pairs)
    obj = json.loads(data, object_pairs_hook=unique)
    require(isinstance(obj, dict), "需要 JSON 对象")
    return obj


def inspect(packet, goal, previous):
    name = re.fullmatch(r'(M[1-5])-R([0-9]{2,})[.]zip', packet.name)
    require(name and int(name[2]) > 0, "送审文件名不正确")
    stage = name[1]
    with zipfile.ZipFile(packet) as z:
        entries = z.infolist()
        require(len(entries) <= 3000 and sum(i.file_size for i in entries) <= 256*1024**2,
                "请精简送审包，完整构建留在本地")
        files = {}
        seen = set()
        for i in entries:
            n = i.filename.rstrip('/')
            require(not (set(n.split('/')) & {'', '.', '..'}) and not re.search(r'[\\:\x00-\x1f]', n)
                    and not stat.S_ISLNK(i.external_attr >> 16) and not i.flag_bits & 1,
                    "存在非普通路径、链接或加密项")
            require(n.casefold() not in seen, "同一路径出现多次")
            seen.add(n.casefold())
            if not i.is_dir() and i.file_size:
                files[n] = i.file_size
        required = ['manifest.json', 'review.md', 'changes.diff', 'audit.md']
        required += ['cases/' + c + '.md' for c in CASES[stage].split()]
        for f in required:
            require(f in files, "缺少 " + f)
        require(any(f.startswith("evidence/") for f in files), "缺少原始证据")
        require(files['manifest.json'] < 65536 and z.testzip() is None, "清单过大或文件损坏")
        m = parse(z.read('manifest.json'))
    require(m.get('packet') == packet.name, "清单与包名不符")
    for key in ('uuflow', 'helper', 'goal'):
        require(re.fullmatch('[0-9a-f]{40}', m.get(key,'')), "提交标识错误 " + key)
    require(m['goal'] == goal, "任务书版本不符")
    builds = m.get('builds')
    require(isinstance(builds, dict) and builds and all(k.strip() and re.fullmatch('[0-9a-f]{64}', v)
            for k,v in builds.items()), "缺少实际构建校验值")
    require('parent' in m and m['parent'] == previous, "前一关回执不符")
    return stage, digest(packet)


def verify(path, goal, preflight):
    packet = path.resolve(strict=True)
    require(re.fullmatch(r'M[1-5]-R[0-9]{2,}[.]zip',packet.name), "包名不符合规范")
    parent = None
    for stage in CASES:
        rounds = sorted((p for p in packet.parent.glob(stage+'-R*.zip')
                         if re.fullmatch(stage+r'-R[0-9]{2,}[.]zip',p.name)),
                        key=lambda p:int(p.stem[4:]))
        require(rounds and len({int(p.stem[4:]) for p in rounds}) == len(rounds), "缺包或轮次重复 " + stage)
        current = rounds[-1]
        require(current == packet or packet.name[:2] != stage, "已有更新轮次")
        actual, sha = inspect(current, goal, parent)
        require(actual == stage, "关次不匹配")
        print(current.name, sha)
        if current == packet and preflight:
            print("材料结构已核对，仍须独立审阅。此结果不能放行。")
            return
        receipt = current.with_suffix('.review.json')
        r = parse(receipt.read_text(encoding='utf-8'))
        require(r.get('packet') == current.name and r.get('sha256') == sha,
                "回执与送审包不符")
        require(r.get('verdict') == 'PASS', "未获通过 " + stage)
        for field in ('checked','findings','carry'):
            require(isinstance(r.get(field), list) and all(isinstance(s,str) and s.strip()
                    for s in r[field]), "无效的回执字段 " + field)
        require(r['checked'] and (stage != 'M5' or not r['carry']), "缺少复核或存在最终留项")
        parent = digest(receipt)
        if current == packet:
            print("外部回执链匹配。核对私有目录原件与当前构建后方可按审阅结论继续。")
            print("receipt_sha256", parent)
            return
    raise ValueError("未找到目标包")


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('packet',type=Path)
    cli.add_argument('--goal',required=True)
    cli.add_argument('--preflight',action='store_true')
    args = cli.parse_args()
    try:
        verify(args.packet,args.goal,args.preflight)
    except (ValueError, TypeError, OSError, RuntimeError, KeyError, zipfile.BadZipFile) as e:
        sys.exit("停止晋级：" + str(e))
