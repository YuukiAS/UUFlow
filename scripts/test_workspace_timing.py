import io
import unittest

from workspace_timing import sessions


class TimingTests(unittest.TestCase):
    def test_separate_connections_and_redact(self):
        stream = io.StringIO("""[12:10] [info] 工作区 连接 +0 ms
[12:10] [info] 工作区 取得控制端 +55 ms
[12:10] [info] secret 工作区 首页控件已启用 +2 ms
[12:10] [info] 工作区 首页控件已启用 +122 ms
[12:10] [info] 工作区 首页控件已启用 +130 ms
[12:10] [info] 工作区 首个窗口可选 +201 ms
[12:10] [info] 工作区 连接 +0 ms
[12:10] [info] 工作区 private +210 ms
[12:10] [info] 工作区 首页控件已启用 +210 ms secret
""")
        rows = list(sessions(stream))
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]['host_ms']['首页控件已启用'], 122)
        self.assertEqual(rows[0]['host_ms']['首个窗口可选'], 201)
        self.assertEqual(rows[1]['host_ms'], {'连接': 0})
        self.assertIn('首个窗口可选', rows[1]['missing'])

    def test_no_session_no_output(self):
        self.assertFalse(list(sessions(['[time] [info] 工作区 目录完成 +1 ms'])))
