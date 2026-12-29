from pathlib import Path
import unittest
from visible_copy import findings, scan


class VisibleCopyTests(unittest.TestCase):
    def test_all_separators(self):
        for code in (0xb7, 0x2022, 0x2027, 0x2219, 0x30fb):
            self.assertTrue(findings('状态' + chr(code) + '设备'))
            self.assertTrue(findings(r'\u{%x}' % code))

    def test_shapes(self):
        for source in ('Circle()\n.fill(.red)', 'ctx.fillEllipse(in: rect)',
                       'NSBezierPath(ovalIn: rect)', 'Image(systemName: "circle.fill")',
                       'Ellipse().frame(width: 4, height: 4)', '<circle r="3"/>'):
            self.assertTrue(findings(source))
        for source in ('Toggle("开关", isOn: $on)', 'Image(systemName: "info.circle")',
                       'Text(app.name)', 'Image(systemName: "xmark.circle.fill")'):
            self.assertFalse(findings(source))

    def test_resources_and_joined_output(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as work:
            assets = Path(work) / 'Assets'
            assets.mkdir()
            (assets / 'test.json').write_text('["x' + chr(0x2022) + 'y"]')
            self.assertEqual(len(scan(Path(work))), 1)
            self.assertTrue(findings(''.join(['abc', chr(0x2219), 'def'])))

    def test_native_surfaces(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as work:
            root = Path(work)
            paths = ('Windows/src/tray.cpp', 'Windows/src/tray.hpp', 'Sources/Tray/ui.c', 'Sources/Tray/ui.h', 'scripts/controller/windows.ps1',
                     'scripts/keyboard/package-trial.zsh', 'scripts/uuflow', 'ROADMAP.md',
                     'Android/res/values/strings.xml', 'Android/src/Menu.java', 'Android/README.md')
            for path in paths:
                target = root / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("label" + chr(0x30fb))
            self.assertEqual(len(scan(root)), len(paths))
        for source in ('FillEllipse(1)', 'DrawEllipse(2)', 'Ellipse(dc, x, y, x + 4, y + 4)'):
            self.assertTrue(findings(source))

    def test_product(self):
        self.assertEqual(scan(Path(__file__).resolve().parents[1]), [])
