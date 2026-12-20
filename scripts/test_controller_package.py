import pathlib
import struct
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class WindowsPackageTests(unittest.TestCase):
    def test_icon_is_complete(self):
        data = (ROOT / 'Assets/AppIcon/Controller.ico').read_bytes()
        self.assertEqual(struct.unpack_from('<HHH', data), (0, 1, 5))
        for i, size in enumerate((16, 24, 32, 48, 64)):
            width, height, _, _, planes, depth, length, start = struct.unpack_from('<BBBBHHII', data, 6+16*i)
            self.assertEqual((width, height, planes, depth), (size, size, 1, 32))
            body = data[start:start+length]
            self.assertEqual(len(body), length)
            self.assertEqual(body[:8], b'\x89PNG\r\n\x1a\n')
            self.assertEqual(struct.unpack_from('>II', body, 16), (size, size))

    def test_roundtrip_zip_includes_real_icon(self):
        script = (ROOT / 'scripts/controller/windows.ps1').read_text(encoding='utf-8')
        self.assertLess(script.index('Compress-Archive'), script.index('Expand-Archive'))
        self.assertLess(script.index('Expand-Archive'), script.index('--self-test'))
        tray = (ROOT / 'Sources/WindowsTray/tray.c').read_text()
        self.assertLess(tray.index('LoadImageW'), tray.index('BOOL ok = exercise'))

    def test_handoff_is_trial_only(self):
        script = (ROOT / 'scripts/controller/windows.ps1').read_text(encoding='utf-8')
        for needle in ('--self-test', 'Compress-Archive', 'swift', 'Controller.ico', 'Get-FileHash',
                       'ControllerCoreTests', 'scripts/controller/check.py', 'ExpectedCommit', 'dumpbin'):
            self.assertIn(needle, script)
        for needle in ('Start-Service', 'Set-ExecutionPolicy', 'Start-Process', 'Invoke-Expression'):
            self.assertNotIn(needle, script)
