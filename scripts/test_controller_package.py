import pathlib
import struct
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class WindowsPackageTests(unittest.TestCase):
    def test_windows_evidence(self):
        from controller.windows_check import require_tests, require_target
        require_target('x86_64-unknown-windows-msvc')
        for wrong in ('aarch64-unknown-windows-msvc', 'x86_64-apple-macosx', ''):
            with self.assertRaises(ValueError):
                require_target(wrong)
        summary = 'Test run with 35 tests in 4 suites passed after 0.12 seconds.'
        require_tests(summary, 35)
        for invalid in ('', summary.replace('35', '0'), summary.replace('35', '34'),
                        summary.replace('passed', 'failed'), summary + '\n' + summary):
            with self.assertRaises(ValueError):
                require_tests(invalid, 35)

    def test_warning_cannot_pollute_json(self):
        from controller.windows_check import run
        import contextlib
        import io
        import json
        import sys
        log = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            output = run(log, [sys.executable, '-c', 'import sys; print("warning",file=sys.stderr); print("{}")'],
                         json_only=True)
        self.assertEqual(json.loads(output), {})
        self.assertIn("warning", log.getvalue())

    def test_host_lab_roundtrip(self):
        script = (ROOT / 'scripts/controller/windows.ps1').read_text()
        flow = (ROOT / '.github/workflows/windows.yml').read_text()
        self.assertIn('UUFlowHostLab-win-x64.zip', flow)
        self.assertIn('UUFlowHostLab-win-x64.zip', script)
        unpacked = script.split('Expand-Archive -LiteralPath $labZip', 1)[1]
        for name in ['callbacks.exe', 'UUFlowHost.exe', 'pipe.cmake', 'workspace.cmake', 'hostLab.sha256=']:
            self.assertIn(name, unpacked)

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
        tray = (ROOT / 'Sources/WindowsTray/tray.c').read_text(encoding='utf-8')
        self.assertLess(tray.index('LoadImageW'), tray.index('BOOL ok = exercise'))

    def test_handoff_is_trial_only(self):
        script = (ROOT / 'scripts/controller/windows.ps1').read_text(encoding='utf-8')
        for needle in ('--self-test', 'Compress-Archive', 'cmake', 'Controller.ico', 'Get-FileHash',
                       'ctest', '--no-tests=error', 'ExpectedCommit', 'dumpbin', '/imports', 'LICENSE', 'UUFlow-win-x64.zip', 'SHA256', '8664'):
            self.assertIn(needle, script)
        for needle in ('Start-Service', 'Set-ExecutionPolicy', 'Start-Process', 'Invoke-Expression'):
            self.assertNotIn(needle, script)

    def test_native_build_and_reference(self):
        cmake = (ROOT / 'Windows/CMakeLists.txt').read_text()
        for token in ('CMAKE_CXX_STANDARD 20', 'CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded',
                      'add_executable(UUFlow WIN32', 'tray.c', 'NAME identity', 'NAME panel'):
            self.assertIn(token, cmake)
        self.assertNotIn('swift', cmake.lower())
        old = (ROOT / 'scripts/controller/windows-swift.ps1').read_text()
        self.assertIn('ControllerCoreTests', old)
        flow = (ROOT / '.github/workflows/windows.yml').read_text()
        for item in ('contents: read', 'archive: false', 'persist-credentials: false', 'windows.ps1'):
            self.assertIn(item, flow)
        self.assertNotIn('swift', flow.lower())
