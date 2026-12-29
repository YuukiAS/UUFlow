"""检查自有文案及绘图入口。真实窗口标题、品牌源图与系统控件保留原样。"""
from pathlib import Path
import re

SEPARATOR = re.compile(r"[\u00b7\u2022\u2027\u2219\u30fb]|\\u\{?0*(?:b7|2022|2027|2219|30fb)\}?", re.I)
SHAPE = re.compile(r'\b(?:Circle|Ellipse|DrawEllipse|FillEllipse|fillEllipse|strokeEllipse|addEllipse)\s*\(|ovalIn:|'
                   r'"(?:circle(?:\.fill)?|smallcircle\.filled\.circle)"|<circle\b')


def findings(text):
    return [m.group(0) for pattern in (SEPARATOR, SHAPE) for m in pattern.finditer(text)]


def scan(root: Path):
    paths = list(root.glob('README*.md')) + list(root.glob('docs/**/*.md'))
    paths += [p for p in (root / 'Android').rglob('*') if p.suffix in ('.java', '.xml', '.md')]
    paths += [p for directory in ('Sources', 'Assets', 'scripts', 'Windows') for p in (root / directory).rglob('*')
              if p.suffix in ('.swift', '.strings', '.xcstrings', '.svg', '.json', '.c', '.h', '.cpp', '.hpp', '.ps1', '.zsh', '.plist')]
    paths.extend(p for p in (root / 'ROADMAP.md', root / 'scripts/uuflow') if p.is_file())
    result = []
    for path in sorted(paths):
        for i, line in enumerate(path.read_text().splitlines(), 1):
            # 点击探针显示实际触点，触屏按钮的圆形背景承载命中目标。
            if path.name == 'ScreenProbe.swift' and 'ovalIn: NSRect(x: tap.x' in line:
                continue
            if path.name == 'TouchWidgets.swift' and 'background(TouchTokens.Color.background, in: Circle())' in line:
                continue
            for match in findings(line):
                result.append(f'{path.relative_to(root)}:{i} {match}')
    return result
